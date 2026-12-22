import Accelerate
import Foundation
import VFXCore

/// An effect at work on one clip.
class SoundUnit {
    /// The settings over 256 samples, and where these lie.
    struct Moment {
        /// At the first sample and just after the last one.
        let from: ParamValues, to: ParamValues
        /// Nothing moves the settings, now or later.
        let isFixed: Bool
        /// The composition's sample the first one belongs to.
        let time: Int
        /// The same counted from the start of the source, for things that swing: it goes on over cuts.
        let clock: Int
    }
    /// Samples its output comes later than its input.
    var delay: Int { 0 }
    /// Seconds it needs to settle when it starts in the middle of a clip.
    func memory(_ p: ParamValues) -> Double { 0.05 }
    /// Seconds it goes on after the sound has ended.
    func tail(_ p: ParamValues) -> Double { 0 }
    /// Called once, for effects that listen to other clips.
    func meet(_ voice: Voice, in plan: SoundPlan, _ pool: SourcePool) {}
    /// Changes 256 samples in place.
    func run(_ l: Samples, _ r: Samples, _ m: Moment) {}
}

enum SoundUnits {
    static func make(_ id: String) -> SoundUnit? { nil }
}
