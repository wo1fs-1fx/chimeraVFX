import EditCore
import Foundation

/// Color grades made with ChimeraFX. The drawing is in EditRender (ChimeraFX.install).
enum LookEffects {
    static let all: [EffectDef] = [
        EffectDef("chimeraFX", "ChimeraFX Look", .color,
                  about: "Grades the picture with a ChimeraFX look: color, film grain, halation, glow and lens softness in one step.",
                  tags: ["look", "grade", "color grade", "film look", "lut", "chimera", "chimerafx", "filter", "cinematic", "studio"],
                  params: [
                      ParamSpec(id: "look", name: "Look", kind: .look, def: .text(""), help: "A look made in ChimeraFX Studio, or the name of one"),
                      .percent("strength", "Strength", 100, 0...100, "How much of the look shows"),
                  ],
                  presets: ["Honey Hour", "North Light", "Golden Reel", "Long Take", "Midnight Blue", "Old Postcard", "Silver", "Teal Punch", "Cloud Nine", "Party Flash"]
                      .map { EffectPreset($0, ["look": .text($0)]) },
                  animated: true, custom: true),
    ]
}
