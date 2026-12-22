import Foundation
import VFXCore
import VFXEffects
import VFXRender

// fxlab: checks and draws effects while they are being written.
EffectLibrary.install()
exit(Lab.main(Array(CommandLine.arguments.dropFirst())))
