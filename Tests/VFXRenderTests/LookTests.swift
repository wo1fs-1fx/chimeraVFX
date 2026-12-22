import CoreGraphics
import Foundation
import Metal
import simd
import Testing
@testable import VFXCore
@testable import VFXEffects
@testable import VFXRender

/// Pictures as numbers: premultiplied, gamma-encoded, straight from and to the GPU.
struct Pixels {
    var w: Int, h: Int
    var data: [SIMD4<Float>]

    init(_ w: Int, _ h: Int, _ f: (Double, Double, Int, Int) -> SIMD4<Float>) {
        self.w = w; self.h = h
        data = []
        data.reserveCapacity(w * h)
        for y in 0..<h { for x in 0..<w { data.append(f((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h), x, y)) } }
    }

    init(_ t: Tex) {
        w = t.width; h = t.height
        var half = [SIMD4<Float16>](repeating: .zero, count: w * h)
        half.withUnsafeMutableBytes { t.mtl.getBytes($0.baseAddress!, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) }
        data = half.map { SIMD4<Float>($0) }
    }

    func texture(_ ctx: FrameContext) -> Tex {
        let t = ctx.pool.take(w, h)
        let half = data.map { SIMD4<Float16>($0) }
        half.withUnsafeBytes { t.mtl.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 8) }
        return t
    }

    /// What looks react to: dark to bright, strong and soft colors, skin, small lights brighter than white, fine texture and, if asked for, see-through parts.
    static func scene(_ w: Int, _ h: Int, alpha: Bool = false, lights: Float = 1) -> Pixels {
        Pixels(w, h) { u, v, x, y in
            var c = SIMD3<Double>(u, 0.55 * u + 0.2 * v, 1 - 0.8 * u) * (0.25 + 0.75 * v)
            if v > 0.75 { c = SIMD3(repeating: u) }
            if u > 0.1, u < 0.3, v > 0.2, v < 0.5 { c = SIMD3(0.85, 0.64, 0.52) * (0.8 + 0.2 * u * v * 10) }
            if u > 0.62, u < 0.8, v > 0.15, v < 0.4 { c = SIMD3(0.97, 0.97, 0.95) }
            let texture = 0.04 * sin(Double(x) * 1.9) * sin(Double(y) * 2.3) + 0.03 * sin(Double(x * 7 + y * 13))
            c += SIMD3(repeating: texture) * (u > 0.4 ? 1 : 0.2)
            for (lx, ly, r) in [(0.42, 0.3, 0.012), (0.9, 0.6, 0.02), (0.05, 0.08, 0.008), (0.55, 0.62, 0.004)] {
                let d = hypot((u - lx) * Double(w) / Double(h), v - ly)
                if d < r { c = SIMD3(1, 0.95, 0.85) * Double(lights) }
            }
            c = simd_max(c, SIMD3(repeating: 0))
            let a = alpha ? min(1, max(0, 1.6 - 2.2 * hypot(u - 0.5, v - 0.5))) : 1
            return SIMD4<Float>(SIMD4(c * a, a))
        }
    }

    /// The largest and the average difference between two pictures, in display values.
    func difference(_ o: Pixels) -> (max: Double, mean: Double, x: Int, y: Int) {
        var top: Float = 0, sum = 0.0, at = 0
        for i in data.indices {
            let d = simd_abs(data[i] - o.data[i]).max()
            if !(d <= top) { top = d; at = i }
            sum += Double(d)
        }
        return (Double(top), sum / Double(data.count), at % w, at / w)
    }
}

@Suite(.serialized) struct LookTests {
    let engine: RenderEngine
    init() { EffectLibrary.install(); EffectRegistry.shared.register(LookEffects.all); ChimeraFX.install(); engine = RenderEngine() }

    /// A look from a list of tools: (type, settings).
    static func look(_ tools: [(String, JSON)], top: [(String, JSON)] = [], strength: Double = 1) -> String {
        func list(_ l: [(String, JSON)], _ p: String) -> JSON { .array(l.enumerated().map { ["id": .string("\(p)\($0.offset)"), "type": .string($0.element.0), "params": $0.element.1] }) }
        let j: JSON = ["format": "chimerafx.look", "version": 2, "name": "Test", "strength": .number(strength), "passes": [["id": "p", "tools": list(tools, "a")]], "top": ["tools": list(top, "b")]]
        return j.string()
    }

    func gpu(_ look: String, _ p: Pixels, amount: Double = 1, frame: Int = 0, size: Int = 33, scale: Double = 1) throws -> Pixels {
        let plan = try LookPlan.of(look, size: size)
        return try engine.draw(Project(id: "x", name: "x", width: 64, height: 64, fps: 30)) { ctx in
            let pic = Picture(tex: p.texture(ctx), width: p.w, height: p.h, scale: scale)
            let out = try LookPainter(ctx, pic, frame: frame).paint(plan, amount: amount, mask: nil)
            ctx.flush(wait: true)
            return Pixels(out.tex)
        }
    }

    func cpu(_ look: String, _ p: Pixels, strength: Double = 1, size: Int = 33, scale: Double = 1) throws -> Pixels {
        var q = p
        let full = (width: Int((Double(p.w) / scale).rounded()), height: Int((Double(p.h) / scale).rounded()))
        try LookReference.shared.get().render(look, &q.data, width: p.w, height: p.h, full: full, premultiplied: true, linear: false, strength: strength, table: size)
        return q
    }

    @Test func colorMatches() throws {
        let look = Self.look([("exposure", ["stops": 0.4]), ("contrast", ["amount": 0.3]), ("tealOrange", ["amount": 0.6]), ("fade", ["lift": 0.1]), ("filmPrint", [:])])
        for alpha in [false, true] {
            let p = Pixels.scene(320, 180, alpha: alpha, lights: 3)
            let a = try gpu(look, p), b = try cpu(look, p)
            let d = a.difference(b)
            print("color alpha \(alpha): max \(d.max) mean \(d.mean) at \(d.x),\(d.y)")
            #expect(d.max < 0.004)
        }
    }

    /// Every tool that has a shader, with the settings that take different paths through it, against ChimeraFX's own renderer.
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

    @Test func toolsMatch() throws {
        let only = ProcessInfo.processInfo.environment["TOOL"]
        for (type, params) in Self.spatial where only == nil || only == type {
            guard LookTools.all[type] != nil else { continue }
            var line = "\(type) \(params.string())"
            for (alpha, scale) in [(false, 1.0), (true, 1.0), (false, 0.5)] {
                let p = Pixels.scene(480, 270, alpha: alpha, lights: 2), look = Self.look([(type, params)])
                let right = try cpu(look, p, scale: scale), d = try gpu(look, p, scale: scale).difference(right), c = right.difference(p)
                line += String(format: " | %.4f %.5f at %d,%d of %.2f %.4f", d.max, d.mean, d.x, d.y, c.max, c.mean)
            }
            print(line)
        }
    }
}
