import EditCore
import EditEffects
import EditRender
import Foundation

// fxlab: checks and draws effects while they are being written.
EffectLibrary.install()
exit(Lab.main(Array(CommandLine.arguments.dropFirst())))
