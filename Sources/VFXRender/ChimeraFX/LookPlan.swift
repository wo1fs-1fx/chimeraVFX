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

    /// Points along each side of a color table, for finished pictures and for quick ones. White lies at 0.8 of a side, where the tables
    /// have a bend: with these numbers a point is exactly there. (With ChimeraFX's own 65 and 33, white comes out up to 2 and 5 % too bright.)
    static let full = 66, small = 36

    private final class Slot: @unchecked Sendable {
        let look: String
        /// Held while the plan is made.
        let making = NSLock()
        var plan: Result<LookPlan, Error>?
        /// Stands in line to be made in the background.
        var waits = false
        init(_ look: String) { self.look = look }
    }
    private static let lock = NSLock()
    /// By size of the tables, so that a long list of small pictures doesn't push out what plays. The one asked for last is at the end.
    nonisolated(unsafe) private static var slots: [Int: [Slot]] = [:]
    /// How many plans of a size are kept. A full one takes 2 MB for each of its tables, mostly one or two.
    static let most = 48

    private static func slot(_ look: String, _ size: Int) -> Slot {
        lock.lock(); defer { lock.unlock() }
        var list = slots[size] ?? []
        // Compared, not hashed: a look with a LUT in it can be two million letters long, and this is asked for every picture.
        let s = list.lastIndex { $0.look == look }.map { list.remove(at: $0) } ?? Slot(look)
        list.append(s)
        if list.count > most { list.removeFirst() }
        slots[size] = list
        return s
    }

    private static func fill(_ s: Slot, _ size: Int) throws -> LookPlan {
        s.making.lock(); defer { s.making.unlock() }
        if let p = s.plan { return try p.get() }
        let made = Result { try LookPlan(s.look, size: size) }
        s.plan = made
        return try made.get()
    }

    /// The plan for a look. Its color is baked the first time it is asked for; whoever else needs it meanwhile waits.
    static func of(_ look: String, size: Int = full) throws -> LookPlan { try fill(slot(look, size), size) }

    /// The plan for a picture that is wanted right away: one with small tables, made in a sixth of the time, until the full one is ready.
    static func quick(_ look: String) throws -> LookPlan {
        let s = slot(look, full)
        if s.making.try() {
            defer { s.making.unlock() }
            if let p = s.plan { return try p.get() }
        }
        let p = try of(look, size: small)
        later(s)
        return p
    }

    static let background = DispatchQueue(label: "ChimeraFX looks", qos: .utility)
    nonisolated(unsafe) private static var waiting = 0

    /// Makes a full plan in the background, one after the other. When several are waiting behind it already, it is left out: then somebody
    /// is moving a slider through looks that nobody sees again. A look that is still there gets in line again with its next picture.
    private static func later(_ s: Slot) {
        lock.lock(); defer { lock.unlock() }
        guard !s.waits else { return }
        s.waits = true
        waiting += 1
        background.async {
            lock.lock()
            s.waits = false
            waiting -= 1
            let hurry = waiting > 4
            lock.unlock()
            if !hurry { _ = try? fill(s, full) }
        }
    }
}
