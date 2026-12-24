import EditCore
import Foundation

/// Finds things in media: beats, cuts, silence, what is in the picture.
public enum Analysis {
    public struct Beats: Sendable {
        public let bpm: Double
        public let beats: [Double]
        /// The first beat of each bar.
        public let bars: [Double]
        /// How clearly the sound repeats with the beat, 0…1: about 0.05 for speech and noise, 0.3 to 1 for music.
        public let confidence: Double
        public init(bpm: Double, beats: [Double], bars: [Double], confidence: Double = 1) { self.bpm = bpm; self.beats = beats; self.bars = bars; self.confidence = confidence }
        /// Speech, noise and free playing have no beat: then the tempo is 0 and the lists are empty.
        public var found: Bool { !beats.isEmpty }
    }
}

extension MediaItem {
    /// Beats belong to the file they were found in.
    public mutating func keep(_ b: Analysis.Beats) { beats = b.beats; bars = b.bars; bpm = b.found ? b.bpm : nil }
}
