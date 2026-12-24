import EditCore
import Foundation

/// The effects, generators, transitions and sound effects that come with the app.
public enum EffectLibrary {
    /// In library order.
    public static let all: [EffectDef] = ColorEffects.all + LookEffects.all + BlurEffects.all + LightEffects.all + DistortEffects.all + StylizeEffects.all + PaintEffects.all
        + RetroEffects.all + PrintEffects.all + GlitchEffects.all + Y2KEffects.all + TrippyEffects.all + KeyEffects.all + GenerateEffects.all + TimeEffects.all + FrameEffects.all
        + SoundEffects.all + TransitionEffects.all + [sample]

    /// What effects are shown on when there is no footage: a generator like the others.
    public static let sample = SampleFootage.city

    /// Makes them known to the renderer and the commands. Call once at startup.
    public static func install() {
        EffectRegistry.shared.register(all)
        PresetRegistry.shared.register(motions: MotionPresets.all, titles: TitlePresets.all, stacks: EffectStacks.all)
    }
}
