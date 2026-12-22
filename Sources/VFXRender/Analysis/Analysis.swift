import CoreGraphics
import Foundation
import Metal
import VFXCore

/// Finds things in media: beats, cuts, silence, what is in the picture.
public enum Analysis {
    public struct Beats: Sendable {
        public let bpm: Double
        public let beats: [Double]
        /// The first beat of each bar.
        public let bars: [Double]
        public init(bpm: Double, beats: [Double], bars: [Double]) { self.bpm = bpm; self.beats = beats; self.bars = bars }
    }

    /// The beat of a piece of music, as seconds into the file.
    public static func beats(_ item: MediaItem, project: ID) throws -> Beats { throw CommandError("Beat detection is not built yet.") }
    /// Where a video cuts to another shot, as seconds into the file. `sensitivity` 0…1.
    public static func scenes(_ item: MediaItem, project: ID, sensitivity: Double = 0.5) throws -> [Double] { throw CommandError("Scene detection is not built yet.") }
    /// Quiet parts at least `minimum` seconds long, below `threshold` decibels.
    public static func silences(_ item: MediaItem, project: ID, threshold: Double = -38, minimum: Double = 0.5) throws -> [ClosedRange<Double>] { throw CommandError("Silence detection is not built yet.") }
    /// What a picture shows, in a few words, most certain first ("beach", "person", "dog"), with any text that can be read in it.
    public static func describe(_ image: CGImage) -> (labels: [String], text: [String], faces: Int) { ([], [], 0) }
}

/// Finds the person or main subject of a picture with Vision.
public final class SubjectFinder: SubjectSource, @unchecked Sendable {
    public init() {}
    public func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? { nil }
}
