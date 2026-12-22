import AppKit
import VFXAgent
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
        guard let mine = project, mine.id == p.id, !p.same(as: mine) else { return }
        let last = done.last
        DispatchQueue.global(qos: .utility).async { [store] in store.keep(mine, what: last?.name ?? "", who: last?.who ?? "") }
        received(from: "another program", "Changes From Outside", p)
        say("Another program changed “\(p.name)”. This is the new version.", [.init(title: "Keep Mine") { [weak self] in
            if self?.done.last?.who == "another program" { self?.undo() } else { self?.say("You changed more since then. Undo leads back to your version.") }
        }])
    }

    /// The size, frame rate and background, in the inspector: that is what it shows when nothing is selected.
    func showFormat() { clearSelection(); panels.showInspector = true }

    /// ⌘S. Everything is saved by itself, but many hands do this anyway, and whoever does it for the first time may wonder.
    func saveByHand() {
        guard let p = project else { return }
        if saveNow() {
            guard !Saved.bool("knowsSaving", false) else { return }
            Saved.set("knowsSaving", true)
            say("Saved. This happens by itself, too, after every change.")
        } else if let why = saveProblem { say("“\(p.name)” is not saved. \(why)", bad: true) }
    }

    /// Opens what was open when the app was quit. A project that ends the app as soon as it is opened would do so at every start: after two of
    /// them in a row it waits on the start screen.
    func reopen() {
        let last = Saved.text("lastProject", ""), falls = Saved.number("falls", 0)
        guard !last.isEmpty, store.exists(last) else { return }
        do {
            let p = try store.load(last)
            if falls >= 2 {
                Saved.set("falls", nil)
                return say("chimeraVFX stopped twice when it opened “\(p.name)”, so it is closed now.", bad: true, [.init(title: "Open It Anyway") { [weak self] in self?.open(last) }])
            }
            Saved.set("falls", falls + 1)
            Saved.keep()
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { Saved.set("falls", nil) }
            open(p)
        } catch { if let p = store.problems().first(where: { $0.id == last }) { start.explain(p) } }
    }

    /// The versions people go back to: of what an agent does in a minute they need only the last one, and none of when it was empty.
    nonisolated static func versions(_ id: ID, _ store: ProjectStore) -> [Version] {
        var last: (who: String, slot: Int)?
        return store.versions(id).filter { v in
            let now = (who: v.head.who, slot: Int(v.head.at.timeIntervalSince1970 / 600))
            defer { last = now }
            return v.head.clips > 0 && (now.who.isEmpty || last.map { $0 != now } ?? true)
        }
    }

    /// Goes back to an earlier version, as a step of its own.
    func goBack(to v: Version) {
        saveNow()
        guard let now = project else { return }
        attempt {
            let old = try store.version(v, of: now.id), was = revision
            store.keep(now.id)
            edit("Go Back to \(Ago.moment(v.head.at))") { $0.goBack(to: old) }
            if revision == was { return say("That is how it is now.") }
            say("This is how it was \(Ago.at(v.head.at)).", [.init(title: "Undo") { [weak self] in self?.undo() }])
        }
    }

    func revealProject() {
        guard let p = project else { return }
        saveNow()
        Finder.show([Places.projects.appendingPathComponent("\(p.id).json")])
    }
}
