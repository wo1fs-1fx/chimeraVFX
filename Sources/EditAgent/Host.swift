import EditCore
import Foundation

/// A project in the list, without loading all of it.
public struct ProjectInfo: Codable, Hashable, Sendable, Identifiable {
    public var id: ID
    public var name: String
    public var modified: Date
    public var width: Int
    public var height: Int
    public var fps: Double
    public var duration: Double
    public var clips: Int
    public init(id: ID, name: String, modified: Date, width: Int, height: Int, fps: Double, duration: Double, clips: Int) {
        self.id = id; self.name = name; self.modified = modified; self.width = width; self.height = height; self.fps = fps; self.duration = duration; self.clips = clips
    }
    public init(_ p: Project) {
        let c = p.mainComp
        self.init(id: p.id, name: p.name, modified: p.modified, width: c.width, height: c.height, fps: c.fps, duration: c.duration, clips: c.clips.count)
    }
}

/// What a person has in front of them in the app.
public struct OpenState: Codable, Hashable, Sendable {
    public var project: ID
    public var comp: ID
    public var playhead: Double
    public var selection: [ID]
    public init(project: ID, comp: ID, playhead: Double, selection: [ID]) { self.project = project; self.comp = comp; self.playhead = playhead; self.selection = selection }
}

/// Where commands find projects and leave their changes: the running app (the project on screen changes live and can be undone),
/// or the files when the app is closed. Every method can be called from any thread.
public protocol CommandHost: AnyObject, Sendable {
    /// The files of the projects.
    var store: ProjectStore { get }
    /// Newest first.
    func projects() throws -> [ProjectInfo]
    func load(_ id: ID) throws -> Project
    /// What was left out or put right when its file was last read.
    func remarks(_ id: ID) -> [String]
    /// Runs `change` on the newest version of a project and keeps the result as one undo step. `change` also says what it did, in a few
    /// words ("Add 3 clips"), for the undo menu and the activity list. Nothing is kept when it throws.
    @discardableResult func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R
    func create(_ project: Project, who: String) throws
    /// Moves a project to the Trash.
    @discardableResult func remove(_ id: ID, who: String) throws -> ProjectStore.Removed
    /// Takes back the last change (or brings it back) and says which it was, and whose (`called`); nil when there is none.
    func undo(_ id: ID, redo: Bool, who: String) throws -> String?
    /// nil when no window is open.
    var open: OpenState? { get }
    /// Brings a project, moment or clips on screen. Throws when the app isn't running.
    func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws
}

public extension CommandHost {
    var store: ProjectStore { ProjectStore() }
    func remarks(_ id: ID) -> [String] { [] }

    /// What a step is called for whoever takes it back: with the name of the agent that made it, when that was another one.
    func called(_ what: String, by author: String?, for who: String) -> String {
        let what = what.isEmpty ? "a change" : what
        guard let author, !author.isEmpty, CommandEngine.author(author) != CommandEngine.author(who) else { return what }
        return "\(what) (by \(author))"
    }
}
