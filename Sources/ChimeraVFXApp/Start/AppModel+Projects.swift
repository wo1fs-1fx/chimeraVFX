import AppKit
import VFXCore

// What can be done with the open project as a whole.

extension AppModel {
    func renameProject(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        panels.renaming = false
        guard !n.isEmpty, project?.name != n else { return }
        edit("Rename Project") { $0.name = n }
    }

    /// Makes a copy and goes on in it.
    func duplicateProject() {
        guard let p = project else { return }
        saveNow()
        attempt {
            let c = try store.duplicate(p.id, name: start.freeName(p.name + " Copy"))
            open(c)
            say("This is “\(c.name)” now. “\(p.name)” stays as it was.")
        }
    }

    func revealProject() {
        guard let p = project else { return }
        saveNow()
        Finder.show([Places.projects.appendingPathComponent("\(p.id).json")])
    }
}
