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
        whenSaved { [weak self] in
            guard let self, let p = self.project else { return }
            self.attempt {
                let c = try self.store.duplicate(p.id, name: self.start.freeName(p.name + " Copy"))
                self.open(c)
                self.say("This is “\(c.name)” now. “\(p.name)” stays as it was.")
            }
        }
    }

    /// Another program saved this project while it is open here: its version shows, and Undo brings back the one from here.
    func takeOver(_ p: Project) {
        guard let mine = project, mine.id == p.id else { return }
        var theirs = p
        theirs.modified = mine.modified
        guard theirs != mine else { return }
        received(from: "another program", "Changes From Outside", theirs)
        say("Another program changed “\(p.name)”. This is the new version.", [.init(title: "Keep Mine") { [weak self] in self?.undo() }])
    }

    func revealProject() {
        guard let p = project else { return }
        saveNow()
        Finder.show([Places.projects.appendingPathComponent("\(p.id).json")])
    }
}
