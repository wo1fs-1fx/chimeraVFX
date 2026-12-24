import Accelerate
import CoreGraphics
import EditCore
import Foundation
import Metal

/// `fxlab audit`: tries effects with every setting at both ends, every preset, two sizes and twice at the same moment, and lists what
/// stands out. It finds dead settings, looks that break, change with the size of the picture or cost too much; whether something is
/// beautiful it can't tell.
struct Audit {
    /// A picture made small: enough to compare by.
    private struct Glance {
        var px: [Float]     // four numbers for every cell, 0…100
        /// How different two pictures are on average, in percent (of three colors: alpha is always full).
        func off(_ b: Glance) -> Double {
            var d = [Float](repeating: 0, count: px.count), m: Float = 0
            vDSP_vsub(px, 1, b.px, 1, &d, 1, vDSP_Length(min(px.count, b.px.count)))
            vDSP_meamgv(d, 1, &m, vDSP_Length(px.count))
            return Double(m) * 4 / 3
        }
        /// How far the colors spread; 0 is one flat color.
        var spread: Double {
            (0..<3).map { c -> Double in
                var m: Float = 0, q: Float = 0
                px.withUnsafeBufferPointer { p in
                    vDSP_meanv(p.baseAddress! + c, 4, &m, vDSP_Length(px.count / 4))
                    vDSP_measqv(p.baseAddress! + c, 4, &q, vDSP_Length(px.count / 4))
                }
                return Double(max(0, q - m * m)).squareRoot()
            }.max() ?? 0
        }
    }

    let preview: EffectPreview
    private let small = (w: 480, h: 270)

    private func glance(_ t: MTLTexture, _ cols: Int, _ rows: Int) -> Glance {
        let w = t.width, h = t.height
        var b = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&b, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        if (cols, rows) != (w, h) {
            var small = [UInt8](repeating: 0, count: cols * rows * 4)
            b.withUnsafeMutableBytes { a in small.withUnsafeMutableBytes { z in
                var from = vImage_Buffer(data: a.baseAddress, height: UInt(h), width: UInt(w), rowBytes: w * 4), to = vImage_Buffer(data: z.baseAddress, height: UInt(rows), width: UInt(cols), rowBytes: cols * 4)
                _ = vImageScale_ARGB8888(&from, &to, nil, vImage_Flags(kvImageHighQualityResampling))
            } }
            b = small
        }
        var f = [Float](repeating: 0, count: b.count), k: Float = 100 / 255
        vDSP_vfltu8(b, 1, &f, 1, vDSP_Length(b.count))
        vDSP_vsmul(f, 1, &k, &f, 1, vDSP_Length(b.count))
        return Glance(px: f)
    }

    /// What stands out about an effect. The strength is how much it changes the picture with its default settings, in percent.
    func run(_ d: EffectDef) throws -> (strength: Double, cost: Double, notes: [String]) {
        var notes: [String] = []
        let device = GPU.shared.device, target = RenderEngine.target(device, small.w, small.h), full = RenderEngine.target(device, 1920, 1080), turn = d.kind == .transition
        let moments = [turn ? 1.5 : d.poster, turn ? 1.5 : 2.4]
        preview.measures = false
        preview.stage = nil
        func draw(_ v: [String: Value], _ i: Int = 0) throws -> Glance {
            try preview.draw(d, values: v, into: target, at: moments[i], progress: turn ? [0.3, 0.6][i] : 0.5)
            return glance(target, 160, 90)
        }
        let normal = [try draw([:], 0), try draw([:], 1)]
        // Against the plain picture.
        preview.stage = d.stage
        try preview.draw(nil, into: target, at: moments[0])
        preview.stage = nil
        let strength = normal[0].off(glance(target, 160, 90))
        if strength < 1, d.showcase.isEmpty, !turn { notes.append(String(format: "changes little by default (%.2f %%) and has no showcase", strength)) }

        // The same moment again, after others.
        let again = try draw([:], 0)
        if again.off(normal[0]) > 0.05 { notes.append(String(format: "looks different when drawn again (%.2f %%)", again.off(normal[0]))) }

        // Every setting at its ends.
        for p in d.params {
            var tries: [(String, Value)] = []
            switch p.kind {
            case .number, .angle:
                var ends: [Double] = []
                for x in [p.slider?.lowerBound, p.slider?.upperBound, p.range?.lowerBound, p.range?.upperBound] { if let x, !ends.contains(x), abs(x) < 30000 { ends.append(x) } }
                if p.kind == .angle { ends = [-90, 45, 90] }
                tries = ends.map { ("\($0.short)", .number($0)) }
            case .toggle: tries = [("on", .bool(true)), ("off", .bool(false))]
            case .choice: tries = p.options.map { ($0.id, .text($0.id)) }
            case .color: tries = [("black", .color(.black)), ("yellow", .color(RGBA(1, 0.9, 0)))]
            case .point: tries = [("20,20", .point(Vec2(20, 20))), ("80,70", .point(Vec2(80, 70)))]
            case .text: tries = [("a text", .text("Wq 42"))]
            case .curve: tries = [("a curve", .curve([Vec2(0, 0.3), Vec2(1, 0.5)]))]
            default: continue
            }
            // What it needs to be seen at all.
            var base: [String: Value] = [:], c = p.condition, depth = 0
            while let k = c, depth < 4 {
                if let s = d.param(k.param), !k.holds(s.def), let v = k.over == nil ? k.values.first.flatMap({ s.coerce(.text($0)) }) : (s.slider?.upperBound).map({ .number($0) }) { base[k.param] = v }
                c = d.param(k.param)?.condition; depth += 1
            }
            let from = base.isEmpty ? normal : [try draw(base, 0), try draw(base, 1)]
            var most = 0.0
            for (name, v) in tries where v != p.def {
                for i in 0..<2 {
                    let g = try draw(base.merging([p.id: v]) { $1 }, i), off = g.off(from[i])
                    most = max(most, off)
                    if g.spread < 0.6, from[i].spread > 4, i == 0 { notes.append("\(p.id) = \(name): nothing left but one color") }
                }
            }
            // Fine patterns fade out in small pictures: once more in full size.
            if most < 0.02 {
                func whole(_ v: [String: Value]) throws -> Glance { try preview.draw(d, values: v, into: full, at: moments[0], progress: 0.4); return glance(full, 1920, 1080) }
                let plain = try whole(base)
                for (_, v) in tries where v != p.def && most < 0.02 { most = max(most, try whole(base.merging([p.id: v]) { $1 }).off(plain)) }
                if most < 0.02 { notes.append(String(format: "\(p.id) changes nothing here (%.3f %%)", most)) }
            }
        }

        // Presets: each a look of its own.
        var looks: [(String, [Glance])] = [("the default", normal)]
        for p in d.presets {
            let g = [try draw(p.values, 0), try draw(p.values, 1)]
            if g[0].spread < 0.6, normal[0].spread > 4 { notes.append("preset \(p.name): nothing left but one color") }
            if let twin = looks.first(where: { max($0.1[0].off(g[0]), $0.1[1].off(g[1])) < 0.35 }) { notes.append(String(format: "preset \(p.name) looks like \(twin.0) (%.2f %%)", max(twin.1[0].off(g[0]), twin.1[1].off(g[1])))) }
            looks.append((p.name, g))
        }

        // Two sizes: the same picture in the large.
        for (name, v) in [("default", [:])] + d.presets.prefix(6).map({ ($0.name, $0.values) }) {
            try preview.draw(d, values: v, into: target, at: moments[0], progress: 0.3)
            let a = glance(target, 32, 18)
            try preview.draw(d, values: v, into: full, at: moments[0], progress: 0.3)
            let off = a.off(glance(full, 32, 18))
            if off > 2.5 { notes.append(String(format: "\(name): %.1f %% different at 270 and 1080 lines", off)) }
        }

        // What it costs with everything turned up.
        preview.measures = true
        defer { preview.measures = false }
        func cost(_ v: [String: Value]) throws -> Double {
            var best = Double.infinity
            for i in 0..<3 { try preview.draw(d, values: v, into: full, at: moments[0] + Double(i) / 30, progress: 0.5); best = min(best, preview.cost) }
            return best
        }
        let usual = try cost([:])
        var slow: [(String, Double)] = usual > 6 ? [("by default", usual)] : []
        for p in d.presets { let c = try cost(p.values); if c > 8 { slow.append(("preset \(p.name)", c)) } }
        for p in d.params where p.kind == .number { if let x = p.range?.upperBound, .number(x) != p.def, x < 30000 { let c = try cost([p.id: .number(x)]); if c > max(12, usual * 2) { slow.append(("\(p.id) \(x.short)", c)) } } }
        if !slow.isEmpty { notes.append("slow: " + slow.map { String(format: "\($0.0) %.1f ms", $0.1) }.joined(separator: ", ")) }
        return (strength, usual, notes)
    }
}
