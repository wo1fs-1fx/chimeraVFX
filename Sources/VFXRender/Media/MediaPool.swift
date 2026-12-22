import CoreGraphics
import Foundation
import Metal
import VFXCore

/// Pictures of media files, decoded as they are needed and kept while they are likely to be needed again.
public final class MediaPool: MediaSource, @unchecked Sendable {
    public init() {}

    /// While someone drags the playhead: a frame close to the asked one is fine when it comes sooner.
    public var scrubbing = false

    public func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? { nil }

    /// Closes files that haven't been used for a while.
    public func tidy() {}
}

/// Finds out what a file is.
public enum MediaProbe {
    /// Kinds of file that can be imported.
    public static let extensions: Set<String> = []

    /// Kind, size, length, frame rate and so on. The id is left empty for the caller to fill in. Throws a message people understand.
    public static func inspect(_ url: URL) throws -> MediaItem { throw CommandError("Importing is not built yet.") }
}

/// Small pictures of media files for the timeline and the library, kept in memory and on disk.
public final class Filmstrips: @unchecked Sendable {
    public static let shared = Filmstrips()

    /// The picture nearest to a time, if one is at hand.
    public func cached(_ item: MediaItem, project: ID, at t: Double, height: Int) -> CGImage? { nil }

    /// Makes it in the background. `done` runs on the main thread when there is something new to show.
    public func request(_ item: MediaItem, project: ID, at t: Double, height: Int, done: @escaping @MainActor @Sendable () -> Void) {}
}
