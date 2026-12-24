import EditCore
import EditEffects
import Foundation
import Metal

/// The moving picture effects are previewed on: the library's own sample footage, which needs no file.
public enum SampleScene {
    static var def: EffectDef { EffectLibrary.sample }

    /// The scene at a moment, ready to put effects on.
    static func picture(_ ctx: FrameContext, width: Int, height: Int, at t: Double, show: String = "all", moves: Bool = false) throws -> Picture {
        let scale = Double(min(width, height)) / 1080
        var comp = Comp(id: "sample", name: "Sample", width: Int((Double(width) / scale).rounded()), height: Int((Double(height) / scale).rounded()))
        comp.fixedDuration = 10
        let base = Picture(tex: ctx.pool.take(width, height), width: width, height: height, margin: 0, scale: scale)
        let clip = Clip(id: "sample", kind: .solid, duration: 10)
        let m = EffectMoment(clip: clip, comp: comp, t: t, progress: t / 10, duration: 10, zero: 0, ground: (nil, true))
        return try ctx.apply(Effect(id: "sample", type: def.id), def, def.values(["show": .text(show), "sway": .number(moves ? 100 : 0)]), to: base, moment: m, covers: true, source: nil, earlier: nil)
    }
}
