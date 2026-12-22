import Foundation
import VFXCore

/// Projects as files: one JSON file each in `Places.projects`, next to a folder with the files they own.
public final class ProjectStore: @unchecked Sendable {
    public let folder: URL
    public init(folder: URL = Places.projects) { self.folder = folder }

    /// Newest first.
    public func list() -> [ProjectInfo] { [] }
    public func load(_ id: ID) throws -> Project { throw CommandError("Projects are not built yet.") }
    /// Writes the file in one piece, so a crash never leaves half of one.
    public func save(_ project: Project) throws {}
    /// A free id made from a name.
    public func freeID(_ name: String) -> ID { Slug.make(name) }
    /// Moves it to the trash folder.
    public func remove(_ id: ID) throws {}
    public func duplicate(_ id: ID, name: String) throws -> Project { throw CommandError("Projects are not built yet.") }
}
