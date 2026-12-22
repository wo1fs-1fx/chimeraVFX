import VFXCore

/// Ready-made movement, listed the way the app shows it: arriving, leaving, accents, camera moves, loops.
enum MotionPresets { static let all: [MotionPreset] = Motion.moves.map(\.preset) }
enum TitlePresets { static let all: [TitlePreset] = [] }
enum EffectStacks { static let all: [EffectStack] = [] }
