import Foundation
import Metal
import VFXCore

/// A look made ready to draw: what to do step by step, with its color baked into tables on the GPU.
final class LookPlan: @unchecked Sendable {
    enum Step {
        /// Runs of color tools, as one table.
        case color(MTLTexture)
        /// The look's own strength, applied before the tools that finish the picture.
        case flatten(Double)
        /// Anything that looks at neighboring pixels or at where a pixel is.
        case tool(String, [String: JSON], seed: UInt32)
    }

    /// Passes of a look lie on each other like layers.
    struct Layer {
        let previous: Bool
        let blend: Int
        let opacity: Double
        let steps: [Step]
    }

    static let blends = ["normal", "multiply", "screen", "overlay", "softLight", "luminosity", "color"]

    let name: String
    let strength: Double
    let layers: [Layer]
    let steps: [Step]

    init(_ look: String, size: Int) throws {
        let j = try JSON.parse(LookScript.text("open", look))
        let title = j["name"]?.text ?? "Look", count = j["tables"]?.int ?? 0
        let tables = try LookPlan.textures(LookScript.bake(look, tables: count, size: size), count, size)
        func steps(_ list: JSON?) throws -> [Step] {
            try (list?.array ?? []).compactMap { s in
                if let i = s["table"]?.int, tables.indices.contains(i) { return .color(tables[i]) }
                if let k = s["flatten"]?.double { return k < 1 ? .flatten(k) : nil }
                guard let tool = s["tool"]?.text else { throw CommandError("The look “\(title)” has a step this version doesn't know.") }
                return .tool(tool, s["params"]?.object ?? [:], seed: UInt32(truncatingIfNeeded: s["seed"]?.int ?? 0))
            }
        }
        name = title
        strength = j["strength"]?.double ?? 1
        self.steps = try steps(j["steps"])
        layers = try (j["layers"]?.array ?? []).map { l in
            Layer(previous: l["previous"]?.bool ?? false, blend: LookPlan.blends.firstIndex(of: l["blend"]?.text ?? "") ?? 0, opacity: l["opacity"]?.double ?? 1, steps: try steps(l["steps"]))
        }
    }

    private static func textures(_ colors: [SIMD4<Float16>], _ count: Int, _ n: Int) throws -> [MTLTexture] {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba16Float
        d.width = n; d.height = n; d.depth = n
        d.usage = .shaderRead
        d.storageMode = .shared
        return try (0..<count).map { i in
            guard let t = GPU.shared.device.makeTexture(descriptor: d) else { throw CommandError("There is not enough graphics memory for this look.") }
            colors.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress! + i * n * n * n * 8, bytesPerRow: n * 8, bytesPerImage: n * n * 8) }
            return t
        }
    }

    // MARK: Ready-made plans

    /// Points along each side of a color table. Pictures get what ChimeraFX uses for finished images.
    static let full = 65, small = 33

    private final class Slot { let lock = NSLock(); var plan: Result<LookPlan, Error>?; var used = 0 }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var slots: [String: Slot] = [:]
    nonisolated(unsafe) private static var clock = 0

    /// The plan for a look. Its color is baked the first time it is asked for; whoever else needs it meanwhile waits.
    static func of(_ look: String, size: Int = full) throws -> LookPlan {
        let key = "\(size)|\(look)"
        lock.lock()
        clock += 1
        let slot = slots[key] ?? Slot()
        slots[key] = slot
        slot.used = clock
        if slots.count > 48, let old = slots.min(by: { $0.value.used < $1.value.used })?.key { slots[old] = nil }
        lock.unlock()
        slot.lock.lock(); defer { slot.lock.unlock() }
        if let p = slot.plan { return try p.get() }
        let made = Result { try LookPlan(look, size: size) }
        slot.plan = made
        return try made.get()
    }
}
