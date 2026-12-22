import AppKit
import Foundation
import VFXAgent
import VFXCore

/// Lets agents work on the project that is on screen, live: their changes appear at once and can be undone by the person watching.
/// Projects that aren't open are changed as files.
final class AppHost: CommandHost, @unchecked Sendable {
    private weak var model: AppModel?
    private let store: ProjectStore
    private let files = NSLock()
    /// Works for the person at the Mac: what it changes is their own change, called `name`.
    private let forPerson: Bool
    @MainActor var name = ""

    @MainActor init(_ model: AppModel, forPerson: Bool = false) { self.model = model; store = model.store; self.forPerson = forPerson }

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
        files.lock(); defer { files.unlock() }
        let old = try store.load(id)
        var p = old
        let (r, what) = try change(&p)
        guard !p.same(as: old) else { return r }
        if !forPerson { p.note(who, what) }
        try store.save(p)
        // The person may have opened it in the meantime.
        onMain { model?.received(from: who, what, p) }
        return r
    }

    func create(_ project: Project, who: String) throws { try store.save(project) }

    func remove(_ id: ID) throws {
        try onMain {
            if model?.project?.id == id { throw CommandError("“\(id)” is open in the app right now. Ask the person to close it first, or show another project.") }
        }
        try store.remove(id)
    }

    func undo(_ id: ID, redo: Bool, who: String) throws -> String? {
        try needHands()
        return try onMain {
            guard let m = model, m.project?.id == id else { throw CommandError("Only the project open in the app can be undone from here. Show it first.") }
            guard let s = redo ? m.undone.last : m.done.last else { return nil }
            if redo { m.redo() } else { m.undo() }
            return s.name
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
