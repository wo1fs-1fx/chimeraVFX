import EditCore
import Foundation

/// Commands work on the project files directly: for when the app is closed.
public final class FileHost: CommandHost, @unchecked Sendable {
    public let store: ProjectStore
    public init(store: ProjectStore = ProjectStore()) { self.store = store }

    public func projects() throws -> [ProjectInfo] { store.list() }
    public func load(_ id: ID) throws -> Project { FileHost.fresh(try store.load(id), History(store.history(id)).list(last: History.steps)) }
    public func remarks(_ id: ID) -> [String] { store.remarks(id) }

    @discardableResult public func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R {
        guard store.exists(id) else { throw ProjectMissing(id: id) }
        return try store.locked(id) {
            let old = try store.read(id), history = History(store.history(id)), at = ProjectStore.Stamp(store.file(id))?.date ?? Date()
            let versions = history.list()
            var p = FileHost.fresh(old.project, versions)
            let (r, what) = try change(&p)
            // A command that changes nothing leaves no undo step.
            guard !p.isSaved(as: old.project) else { return r }
            p.modified = Date()
            p.note(who, what)
            let new = try ProjectFile.encode(p)
            // First the history: should this stop halfway, the project is still as it was.
            try history.add(to: versions, before: (old.data, old.project, at), after: (new, p), who: who, what: what)
            try store.write(new, id: id)
            return r
        }
    }

    /// Ids that were given out before an undo aren't given out again.
    private static func fresh(_ project: Project, _ versions: [Version]) -> Project {
        var p = project
        p.counter = max(p.counter, versions.compactMap(\.head.counter).max() ?? 0)
        return p
    }

    public func create(_ project: Project, who: String) throws {
        var p = project
        if p.log.isEmpty { p.note(who, "Created the project") }
        try store.create(p)
    }

    @discardableResult public func remove(_ id: ID, who: String) throws -> ProjectStore.Removed { try store.remove(id) }

    public func undo(_ id: ID, redo: Bool, who: String) throws -> String? {
        guard store.exists(id) else { throw ProjectMissing(id: id) }
        return try store.locked(id) {
            let h = History(store.history(id)), versions = h.list(), hash = History.hash(try Data(contentsOf: store.file(id)))
            guard let now = versions.last(where: { $0.head.hash == hash }) else {
                do { _ = try store.read(id) } catch let e as Unreadable where !redo && !e.isNewer {
                    return "the damage to the file (the damaged one is now \(try store.repaired(id).damaged.path))"
                }
                if versions.isEmpty || redo { return nil }
                throw CommandError("“\(id)” was last changed in the app or by hand, not by a command, so there is nothing here to undo. Open the project in the app to undo that. \(FileHost.back)")
            }
            guard let to = versions.last(where: { redo ? $0.head.from == hash : $0.head.hash == now.head.from }) else {
                // Work of a person isn't for a command to take back.
                if !redo, now.head.from == nil, versions[0].number < now.number { throw CommandError("What was before that was made in the app or by hand, so undo ends here. \(FileHost.back)") }
                return nil
            }
            try store.write(try h.data(to), id: id)
            let step = (redo ? to : now).head
            return called(step.what, by: step.who, for: who)
        }
    }

    private static let back = "The command versions shows how the project was earlier, and goes back there."

    public var open: OpenState? { nil }

    public func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws {
        throw CommandError("The chimeraEDIT app isn't open, so there is no screen to show it on. Open it with: open -a chimeraEDIT. To see a frame without the app use render_frame.")
    }
}

extension Project {
    /// The same once it is saved. (Times and values are rounded then, so what is set once more isn't quite what was read.)
    public func isSaved(as o: Project) -> Bool {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        func like<T: Encodable & Equatable>(_ new: [T], _ old: [T], _ same: (T, T) -> Bool = { _, _ in false }) -> Bool {
            new.count == old.count && zip(new, old).allSatisfy { a, b in a == b || same(a, b) || (try? e.encode(a)).map { $0 == (try? e.encode(b)) } ?? false }
        }
        guard comps.count == o.comps.count, like(media, o.media) else { return false }
        var x = self
        x.media = o.media
        for (i, c) in o.comps.enumerated() {
            // (Beats that are looked for once more are the same ones, with other ids.)
            guard like(comps[i].clips, c.clips), like(comps[i].markers, c.markers, { $0.kind == .beat && $1.kind == .beat && $0.bar == $1.bar && abs($0.t - $1.t) < 1e-6 }) else { return false }
            x.comps[i].clips = c.clips; x.comps[i].markers = c.markers
        }
        return x.same(as: o)
    }
}
