import EditCore

/// Everything ready-made, in the order the app shows it. The looks are in EffectStacks.swift.
enum MotionPresets { static let all: [MotionPreset] = Motion.moves.map(\.preset) }
enum TitlePresets { static let all: [TitlePreset] = TitleScreens.all + TitleLines.all + TitleMotion.all }
