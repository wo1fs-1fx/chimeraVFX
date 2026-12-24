import AppKit
import EditAgent
import EditCore
import Foundation

/// Lets agents work on the project that is on screen, live: their changes appear at once and can be undone by the person watching.
/// Projects that aren't open are changed as files.
final class AppHost: CommandHost, @unchecked Sendable {
    private weak var model: AppModel?
    let store: ProjectStore
    /// For the projects that aren't open.
    private let files: FileHost
    /// Works for the person at the Mac: what it changes is their own change, called `name`.
    private let forPerson: Bool
    @MainActor var name = ""

    @MainActor init(_ model: AppModel, forPerson: Bool = false) { self.model = model; store = model.store; files = FileHost(store: store); self.forPerson = forPerson }

    private func onMain<R>(_ f: @MainActor () throws -> R) rethrows -> R {
        if Thread.isMainThread { return try MainActor.assumeIsolated { try f() } }
        return try DispatchQueue.main.sync { try MainActor.assumeIsolated { try f() } }
    }

    /// Waits while the person is in the middle of a drag, so that nothing jumps under their hand. False when that takes longer than five seconds.
    @discardableResult private func waitForHands() -> Bool {
        for _ in 0..<250 { if !onMain({ model?.gesture != nil }) { return true }; Thread.sleep(forTimeInterval: 0.02) }
        return false
    }
    /// For what can't be done in the middle of a drag.
    private func needHands() throws { if !waitForHands() { throw CommandError("The person at the Mac is in the middle of a drag or of typing. Try again in a moment.") } }

    func projects() throws -> [ProjectInfo] {
        let live = onMain { model?.project }.map { ProjectInfo($0) }
        let all = store.list().filter { $0.id != live?.id }
        return ([live].compactMap { $0 } + all).sorted { $0.modified > $1.modified }
    }

    func load(_ id: ID) throws -> Project {
        if let p = onMain({ model?.project }), p.id == id { return p }
        return try store.load(id)
    }

    /// The person was told about those of the open one.
    func remarks(_ id: ID) -> [String] { onMain { model?.project?.id == id } ? [] : store.remarks(id) }

    func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R {
        if onMain({ model?.project?.id == id }) {
            waitForHands()
            return try onMain {
                guard let m = model, m.project?.id == id, let r = try forPerson ? m.meanwhile({ (try change(&$0).0, name) }) : m.meanwhile(who: who, change) else { throw CommandError("The project was closed.") }
                return r
            }
        }
        var new: (Project, String)?
        let r = try files.edit(id, who: who) { p in
            let (r, what) = try change(&p)
            new = (p, what)
            return (r, what)
        }
        // The person may have opened it in the meantime.
        if let (p, what) = new { onMain { model?.received(from: who, what, p) } }
        return r
    }

    func create(_ project: Project, who: String) throws { try files.create(project, who: who) }

    @discardableResult func remove(_ id: ID, who: String) throws -> ProjectStore.Removed {
        if onMain({ model?.project?.id == id }) { throw CommandError("“\(id)” is open in the app right now. Ask the person to close it first, or show another project.") }
        if onMain({ model?.exports.needs(id) == true }) { throw CommandError("“\(id)” is being exported in the app and needs its files until that is done. Try again then.") }
        let r = try store.remove(id)
        onMain { model?.start.removed(r, by: who) }
        return r
    }

    /// Takes back what agents did. The person's own steps are the person's to undo.
    func undo(_ id: ID, redo: Bool, who: String) throws -> String? {
        try needHands()
        guard onMain({ model?.project?.id == id }) else { return try files.undo(id, redo: redo, who: who) }
        return try onMain {
            guard let m = model, let s = redo ? m.undone.last : m.done.last else { return nil }
            guard s.who != nil else { throw CommandError("The last change (“\(s.name)”) was made by the person at the Mac, who can \(redo ? "bring it back with Shift-Command-Z" : "take it back with Command-Z"). It isn't yours to \(redo ? "redo" : "undo"): change what you made with other commands.") }
            if redo { m.redo() } else { m.undo() }
            return called(s.name, by: s.who, for: who)
        }
    }

    var open: OpenState? {
        onMain {
            guard let m = model, let p = m.project else { return nil }
            return OpenState(project: p.id, comp: m.compID, playhead: m.player.time, selection: m.comp.clips.filter { m.selection.contains($0.id) }.map(\.id))
        }
    }

    func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws {
        try needHands()
        try onMain {
            guard let m = model else { throw CommandError("The app is closing.") }
            if let project, m.project?.id != project {
                guard m.saveNow() else { throw CommandError("“\(m.project?.name ?? "")” is open in the app and can't be saved at the moment, so it stays there. \(m.saveProblem ?? "Another program changed its file.") Try again, or ask the person to close it.") }
                m.open(try store.load(project))
            }
            guard m.project != nil else { throw CommandError("No project is open. Say which one to show.") }
            if let comp, comp != m.compID { if comp == m.project?.main { m.leave(to: 0) } else { m.enter(comp) } }
            if let time { m.player.seek(time) }
            if let select { m.select(Set(select)) }
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
    }
}
