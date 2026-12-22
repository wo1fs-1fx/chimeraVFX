import CoreGraphics
import Foundation
import VFXCore

/// Serves ChimeraFX Studio's pages to a window of ours, with a frame of the video to grade, and takes the finished look back.
/// Only this computer can reach it, and only with the session's token.
public final class StudioSession: @unchecked Sendable {
    /// - Parameters:
    ///   - picture: the frame without the look on it.
    ///   - look: the look to start from (JSON), or nil for a new one.
    ///   - name: what is being graded, shown in the Studio.
    ///   - apply: called on the main thread when the user applies a look (JSON).
    ///   - closed: called on the main thread when the page says goodbye.
    public init(picture: CGImage, look: String?, name: String, apply: @escaping @MainActor @Sendable (String) -> Void, closed: @escaping @MainActor @Sendable () -> Void) throws {
        throw CommandError("ChimeraFX Studio is not built in yet.")
    }

    /// The page to open.
    public var url: URL { URL(string: "http://127.0.0.1/")! }
    /// Another frame, for when the playhead moved.
    public func update(picture: CGImage) {}
    public func stop() {}
}
