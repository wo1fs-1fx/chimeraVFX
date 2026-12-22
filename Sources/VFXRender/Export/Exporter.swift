import CoreGraphics
import Foundation
import VFXCore

public struct ExportSettings: Sendable, Codable, Hashable {
    public enum Format: String, Sendable, Codable, CaseIterable {
        /// Plays everywhere.
        case h264
        /// Smaller at the same quality.
        case hevc
        /// Large files for further editing.
        case prores422
        /// The same, with transparency.
        case prores4444
        case gif
        /// One PNG for each frame, in a folder.
        case png
        /// Sound only.
        case m4a, wav
    }
    public enum Quality: String, Sendable, Codable, CaseIterable { case small, good, high, best }

    public var format = Format.h264
    public var quality = Quality.high
    /// nil keeps the composition's.
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    /// Seconds in the composition; nil uses its range, or all of it.
    public var from: Double?
    public var to: Double?
    public var audio = true
    /// Leaves out the background (ProRes 4444, PNG, GIF).
    public var transparent = false
    public init() {}
}

/// Writes a composition to a file.
public final class Exporter: @unchecked Sendable {
    public struct Result: Sendable {
        public let url: URL
        public let bytes: Int
        public let seconds: Double
        /// Clips and effects that could not be drawn as they should.
        public let problems: [ID: String]
        public init(url: URL, bytes: Int, seconds: Double, problems: [ID: String]) { self.url = url; self.bytes = bytes; self.seconds = seconds; self.problems = problems }
    }

    /// The file name ending for a format.
    public static func ending(_ f: ExportSettings.Format) -> String { "mp4" }

    /// Runs on the calling thread. `progress` gets 0…1 and returns false to stop (a half-written file is removed).
    public static func export(_ project: Project, comp: ID? = nil, to url: URL, _ settings: ExportSettings, media: MediaSource, sound: SoundMixing & SoundSource, subjects: SubjectSource?,
                              progress: (Double) -> Bool = { _ in true }) throws -> Result { throw CommandError("Exporting is not built yet.") }

    /// Frames of a composition side by side with their times, for people and agents who want to see an edit at a glance.
    public static func contactSheet(_ project: Project, comp: ID? = nil, times: [Double], columns: Int, width: Int, engine: RenderEngine) throws -> CGImage { throw CommandError("Contact sheets are not built yet.") }
}
