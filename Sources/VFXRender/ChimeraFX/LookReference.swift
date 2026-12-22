import CCFX
import Foundation
import simd
import VFXCore

/// ChimeraFX's own renderer, on the CPU. It draws the tools that have no shader here, and the tests hold the shaders against it.
final class LookReference: @unchecked Sendable {
    static let shared = Result { try LookReference() }

    private let engine: OpaquePointer
    private let lock = NSLock()
    /// The last few looks, prepared for a picture size.
    private var plans: [(key: String, plan: OpaquePointer)] = []

    private init() throws {
        var why = [CChar](repeating: 0, count: 1024)
        let e = ccfx_engine_load(LookScript.folder.appendingPathComponent("chimerafx-engine.js").path, LookScript.folder.appendingPathComponent("bridge.js").path, &why, 1024)
        guard let e else { throw CommandError("ChimeraFX's renderer did not start: \(String(cString: why))") }
        engine = e
    }

    /// Draws a look on straight or premultiplied pixels (red, green, blue, alpha), in place.
    /// - Parameters:
    ///   - full: the size of the whole picture in its own pixels, when `pixels` is a smaller copy.
    ///   - linear: the numbers are linear light instead of display values.
    func render(_ look: String, _ pixels: inout [SIMD4<Float>], width: Int, height: Int, full: (width: Int, height: Int)? = nil, premultiplied: Bool, linear: Bool, strength: Double = 1, table: Int = LookPlan.full) throws {
        guard pixels.count == width * height, width > 0, height > 0 else { throw CommandError("A look needs a picture.") }
        lock.lock(); defer { lock.unlock() }
        let sw = full?.width ?? width, sh = full?.height ?? height
        let key = "\(width)x\(height) \(sw)x\(sh) \(table)|\(look)"
        var why = [CChar](repeating: 0, count: 1024)
        let plan: OpaquePointer
        if let i = plans.firstIndex(where: { $0.key == key }) { plan = plans[i].plan } else {
            guard let p = ccfx_plan_make(engine, look, Int32(width), Int32(height), Int32(sw), Int32(sh), false, Int32(table), &why, 1024) else { throw CommandError("ChimeraFX can't draw this look: \(String(cString: why))") }
            plans.append((key, p))
            if plans.count > 4 { ccfx_plan_free(plans.removeFirst().plan) }
            plan = p
        }
        let ok = pixels.withUnsafeMutableBytes { b in ccfx_render(plan, b.baseAddress, b.baseAddress, Int32(width), Int32(height), width * 16, 32, premultiplied, linear, strength, &why, 1024) }
        guard ok else { throw CommandError("ChimeraFX can't draw this look: \(String(cString: why))") }
    }
}
