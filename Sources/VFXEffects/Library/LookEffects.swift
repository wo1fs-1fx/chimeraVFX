import Foundation
import VFXCore

/// Color grades made with ChimeraFX. The drawing is in VFXRender (ChimeraFX.install).
enum LookEffects {
    static let all: [EffectDef] = [
        EffectDef("chimeraFX", "ChimeraFX Look", .color,
                  about: "Grades the picture with a ChimeraFX look: color, film grain, halation, glow and lens softness in one step.",
                  tags: ["look", "grade", "color grade", "film look", "lut", "chimera", "chimerafx", "filter", "cinematic", "studio"],
                  params: [
                      ParamSpec(id: "look", name: "Look", kind: .look, def: .text(""), help: "A look made in ChimeraFX Studio, or the name of one"),
                      .percent("strength", "Strength", 100, 0...100, "How much of the look shows"),
                  ],
                  animated: true, custom: true),
    ]
}
