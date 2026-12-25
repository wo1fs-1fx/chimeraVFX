import AppKit
@testable import ChimeraEditApp
import EditAgent
import EditCore
import EditRender
import Foundation
import SwiftUI
import Testing

/// Nothing that was made gets lost: closing, quitting, other programs, slow disks.
@MainActor @Suite(.serialized)
struct SavingTests {
    /// Another program changes the file of a project.
    private func changeOutside(_ id: ID) throws {
        let other = ProjectStore()
        var p = try other.load(id)
        p.notes = "from outside"
        try other.save(p)
    }

    /// While a folder lies where the lock file should be, nothing can be written.
    private func block(_ id: ID, _ on: Bool) throws {
        let u = Places.projects.appendingPathComponent(".locks/\(id)")
        try? FileManager.default.removeItem(at: u)
        if on { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
    }

    /// What was chosen while the app was called chimeraVFX comes along, once, and nothing that was chosen since is written over.
    @Test func settingsFromBeforeTheNewName() throws {
        // (In a folder of their own. Among the settings of whoever runs the tests macOS would write empty files, however they are removed.)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraedit-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.path + "/old", new = folder.path + "/new"
        let d = try #require(UserDefaults(suiteName: new))
        d.setPersistentDomain(["lastProject": "untitled", "recentEffects": ["glow", "vhs"], "snapping": false], forName: old)
        d.set(true, forKey: "snapping")
        Saved.carryOver(from: old, to: d, as: new)
        #expect(d.string(forKey: "lastProject") == "untitled" && d.stringArray(forKey: "recentEffects") == ["glow", "vhs"] && d.bool(forKey: "snapping"))
        d.removeObject(forKey: "lastProject")
        Saved.carryOver(from: old, to: d, as: new)
        #expect(d.object(forKey: "lastProject") == nil)
        // An old copy of the app that is used again still has its own.
        #expect(d.persistentDomain(forName: old)?["lastProject"] as? String == "untitled")
    }

    @Test func closingKeepsWhatCouldNotBeSaved() throws {
        let m = try ModelBench.open(), id = m.project!.id
        try changeOutside(id)
        m.edit("Rename") { $0.name = "Mine" }
        m.close()
        // Both versions are here: theirs on screen, mine an undo away.
        #expect(m.project?.notes == "from outside")
        m.undo()
        #expect(m.project?.name == "Mine")
        m.close()
        #expect(m.project == nil)
        #expect(try ModelBench.file(id).name == "Mine")
    }

    /// ⌘S writes at once, and says so only the first time. When it can't it says why, every time.
    @Test func savingByHand() throws {
        let m = try ModelBench.open(), id = m.project!.id
        Saved.set("knowsSaving", nil)
        for (name, says) in [("One", true), ("Two", false)] {
            m.edit("Rename") { $0.name = name }
            m.saveByHand()
            #expect(!m.unsaved && (m.toast != nil) == says)
            #expect(try ModelBench.file(id).name == name)
            m.endToast()
        }
        try block(id, true)
        m.edit("Rename") { $0.name = "Three" }
        m.saveByHand()
        #expect(m.unsaved && m.toast?.bad == true)
        try block(id, false)
        m.saveByHand()
        #expect(try ModelBench.file(id).name == "Three")
    }

    @Test func openingAnotherKeepsWhatCouldNotBeSaved() throws {
        let m = try ModelBench.open(), id = m.project!.id, other = try ModelBench.saved("Other")
        try changeOutside(id)
        m.edit("Rename") { $0.name = "Mine" }
        m.open(other.id)
        #expect(m.project?.id == id)
        m.undo()
        #expect(m.project?.name == "Mine")
    }

    @Test func asksWhenNothingCanBeWritten() throws {
        let m = try ModelBench.open(), id = m.project!.id, other = try ModelBench.saved("Other")
        try block(id, true)
        m.edit("Rename") { $0.name = "Mine" }
        m.open(other.id)
        #expect(m.project?.name == "Mine")
        m.panels.question?.action()     // "Try Again", too early
        #expect(m.project?.name == "Mine")
        try block(id, false)
        try #require(m.panels.question).action()
        #expect(m.project?.id == other.id)
        #expect(try ModelBench.file(id).name == "Mine")
    }

    @Test func discardingGoesOn() throws {
        let m = try ModelBench.open(), id = m.project!.id
        try block(id, true)
        m.edit("Rename") { $0.name = "Mine" }
        m.close()
        try #require(m.panels.question?.other).action()
        #expect(m.project == nil && !m.unsaved)
    }

    @Test func quittingAsks() throws {
        _ = NSApplication.shared
        let d = AppDelegate()
        d.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        d.model.open(try ModelBench.saved("Quitting", d.model.store))
        try block(d.model.project!.id, true)
        d.model.edit("Rename") { $0.name = "Mine" }
        #expect(d.applicationShouldTerminate(NSApplication.shared) == .terminateCancel)
        #expect(d.model.panels.question != nil)
        try block(d.model.project!.id, false)
        #expect(d.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
    }

    @Test func triesAgainByItself() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        m.saveDelay = (0.02, 0.2, 0.05)
        try block(id, true)
        m.edit("Rename") { $0.name = "Mine" }
        #expect(await ModelBench.until { m.saveProblem != nil })
        try block(id, false)
        #expect(await ModelBench.until { !m.unsaved })
        #expect(m.saveProblem == nil)
        #expect(try ModelBench.file(id).name == "Mine")
    }

    /// (A project without a file: the disk was full when it was made.)
    @Test func aProjectWithoutAFileGetsOne() async throws {
        let m = try ModelBench.open()
        m.saveDelay = (0.02, 0.2, 0.05)
        let p = Project(id: m.store.freeID("Without"), name: "Without", width: 100, height: 100, fps: 30)
        m.open(p)
        #expect(await ModelBench.until { !m.unsaved })
        #expect(m.store.exists(p.id))
    }

    @Test func savingNowWaitsForTheSaveThatIsRunning() async throws {
        let m = try ModelBench.open()
        m.saveDelay = (0.01, 0.2, 0.05)
        m.edit("Fill") { p in for i in 0..<5000 { p.media.append(MediaItem(id: "m\(i)", name: "x", kind: .image, path: "/x\(i)")) } }
        // Some of these find it being written.
        for i in 0..<12 {
            m.edit("Count") { $0.notes = "\(i)" }
            try await Task.sleep(nanoseconds: UInt64(8 + i * 4) * 1_000_000)
            m.saveNow()
            #expect(!m.unsaved)
            #expect(try ModelBench.file(m.project!.id).notes == "\(i)")
        }
        #expect(try ModelBench.file(m.project!.id).media.count == 5000)
    }

    @Test func changesWithoutAPauseAreSavedToo() async throws {
        let m = try ModelBench.open(), id = m.project!.id
        m.saveDelay = (0.5, 0.8, 10)
        var n = 0
        // (Never half a second of rest.)
        #expect(await ModelBench.until {
            n += 1
            m.edit("Count") { $0.notes = "\(n)" }
            return (try? ModelBench.file(id))?.notes != nil
        })
        #expect(m.unsaved)
    }

    /// The app and another program change a project in turns, sometimes both at once. All that either of them made is in the file, or in
    /// what Undo leads back to.
    @Test(arguments: 0..<(3 * ModelFuzzTests.more)) func twoProgramsLoseNothing(_ seed: Int) async throws {
        var d = Chance(seed), made: Set<String> = []
        let m = try ModelBench.open(), id = try #require(m.project?.id), theirs = ProjectStore()
        m.saveDelay = (0.005, 0.02, 0.02)
        func add(_ n: String, _ p: inout Project) { p.edit("main") { $0.markers.append(Marker(id: n, t: 0, name: n)) } }
        for n in 0..<40 {
            if d.chance(0.5) {
                made.insert("mine\(n)")
                m.edit("Mine") { add("mine\(n)", &$0) }
            } else if await Task.detached(operation: { () -> Bool in
                guard var p = try? theirs.load(id) else { return false }
                p.edit("main") { $0.markers.append(Marker(id: "theirs\(n)", t: 0, name: "theirs\(n)")) }
                return (try? theirs.save(p)) != nil
            }).value { made.insert("theirs\(n)") }
            if d.chance(0.5) { try? await Task.sleep(nanoseconds: UInt64(d.roll(0, 25) * 1e6)) }
        }
        while !m.saveNow() { try #require(m.saveProblem == nil) }
        let file = try ModelBench.file(id), all = [file, try #require(m.project)] + m.done.map(\.before)
        #expect(made.subtracting(all.flatMap(\.mainComp.markers).map(\.name)) == [])
        #expect(m.store.changedByOthers(id) || file.same(as: m.project!))
    }

    @Test func openingTheOpenProjectAgainKeepsTheLastChange() throws {
        let m = try ModelBench.open()
        m.edit("Rename") { $0.name = "Newer" }
        m.open(m.project!.id)
        #expect(m.project?.name == "Newer")
        m.close()
        #expect(try ModelBench.file(m.store.list().first { $0.name == "Newer" }!.id).name == "Newer")
    }

    /// A value that is typed but not yet taken with Return is part of the work.
    @Test func whatIsBeingTypedIsSaved() async throws {
        let m = try ModelBench.open(), id = m.project!.id, ring = FieldRing()
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 160, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NumberField(1, place: "a") { v, _ in m.edit("Type") { $0.notes = "\(v)" } }.environment(\.fieldRing, ring))
        window.contentView?.layoutSubtreeIfNeeded()
        ring.wanted = "a"
        #expect(await ModelBench.until(8) { window.firstResponder is NSTextView })
        (window.firstResponder as? NSTextView)?.insertText("25", replacementRange: NSRange(location: 0, length: 1))
        m.close()
        #expect(m.project == nil)
        #expect(try m.store.load(id).notes == "25.0")
    }

    // MARK: Earlier versions

    /// A project with one clip, `n` steps later.
    private func edited(_ n: Int) throws -> AppModel {
        let m = try ModelBench.open { $0.mainComp.clips = [.plain("a", 0, 4)] }
        for i in 1..<(n + 1) { m.editClip("a", "Step \(i)") { $0.name = "\(i)" } }
        return m
    }
    private func names(_ m: AppModel, _ id: ID) throws -> [String] { try AppModel.versions(id, m.store).map { try m.store.version($0, of: id).mainComp.clips[0].name } }

    /// How it was opened and how it was closed can be gone back to, as a step that Undo takes back.
    @Test func closingKeepsAVersion() async throws {
        let m = try edited(3), id = m.project!.id
        m.saveNow()
        m.close()
        #expect(await ModelBench.until { (try? self.names(m, id)) == ["3"] })
        m.open(id)
        m.editClip("a", "Worse") { $0.name = "worse" }
        m.goBack(to: try #require(AppModel.versions(id, m.store).first { $0.head.what == "Step 3" }))
        #expect(m.comp.clips[0].name == "3" && m.toast?.buttons.count == 1)
        m.undo()
        #expect(m.comp.clips[0].name == "worse")
        m.redo()
        #expect(m.comp.clips[0].name == "3")
        // The same once more is no step.
        let steps = m.done.count
        m.goBack(to: try #require(AppModel.versions(id, m.store).first { $0.head.what == "Step 3" }))
        #expect(m.done.count == steps)
        #expect(m.store.versions(id).contains { $0.head.what == "Worse" })
    }

    /// Ten steps back to look at something, a click in the wrong place, and Redo is empty: what was there is still there.
    @Test func whatRedoCantBringBackIsAVersion() async throws {
        let m = try edited(10), id = m.project!.id
        for _ in 0..<7 { m.undo() }
        m.editClip("a", "Slip") { $0.enabled = false }
        #expect(m.undone.isEmpty)
        #expect(await ModelBench.until { m.store.versions(id).contains { $0.head.what == "Step 10" } })
        m.goBack(to: try #require(m.store.versions(id).first { $0.head.what == "Step 10" }))
        #expect(m.comp.clips[0].name == "10" && m.comp.clips[0].enabled)
        // One step back is no loss.
        m.undo(); m.editClip("a", "Slip 2") { $0.enabled = false }
        m.finish()
        #expect(!m.store.versions(id).contains { $0.head.what.hasPrefix("Go Back") })
    }

    /// Agents take back what agents did, never what the person did. In projects that aren't open they have the same steps as without the app.
    @Test func agentsUndoOnlyTheirOwn() async throws {
        let m = try edited(1), id = m.project!.id, host = AppHost(m), other = try ModelBench.saved("Other", m.store) { $0.mainComp.clips = [.plain("a", 0, 4)] }.id
        func agent<R: Sendable>(_ f: @escaping @Sendable () throws -> R) async throws -> R { try await Task.detached { try f() }.value }
        for (p, n) in [(id, "A"), (id, "B"), (other, "C"), (other, "D")] { try await agent { try host.edit(p, who: "Robot") { p in p.edit("main") { $0.clips[0].name = n }; return ((), n) } } }
        #expect(try await agent { try host.undo(id, redo: false, who: "Robot") } == "B")
        #expect(try await agent { try host.undo(id, redo: false, who: "Robot") } == "A")
        await #expect(throws: CommandError.self) { try await agent { try host.undo(id, redo: false, who: "Robot") } }
        #expect(m.comp.clips[0].name == "1" && m.undone.count == 2)
        #expect(try await agent { try host.undo(id, redo: true, who: "Robot") } == "A")
        #expect(try await agent { try host.undo(other, redo: false, who: "Robot") } == "D")
        #expect(try ModelBench.file(other).mainComp.clips[0].name == "C")
        #expect(try await agent { try host.undo(other, redo: true, who: "Robot") } == "D")
        #expect(try ModelBench.file(other).mainComp.clips[0].name == "D")
        // Two agents that make a project of the same name get two projects.
        let new = Project(id: other, name: "Other")
        await #expect(throws: ProjectExists.self) { try await agent { try host.create(new, who: "Robot") } }
        #expect(try ModelBench.file(other).mainComp.clips[0].name == "D")
    }

    /// An agent throws a project away: the person is told, and gets it back with a click.
    @Test func whatAgentsThrowAwayComesBack() async throws {
        let m = try ModelBench.open(), other = try ModelBench.saved("Precious", m.store).id, host = AppHost(m)
        _ = try await Task.detached { try host.remove(other, who: "Robot") }.value
        #expect(!m.store.exists(other) && m.toast?.text == "Robot moved “Precious” to the Trash.")
        try #require(m.toast?.buttons.first).run()
        #expect(await ModelBench.until { m.store.exists(other) })
        #expect(try ModelBench.file(other).name == "Precious")
    }

    /// What a person exports needs its project until that is over, whoever wants to throw it away.
    @Test func whatIsBeingExportedStays() async throws {
        let m = try ModelBench.open(), film = try ModelBench.saved("Film", m.store) { $0.mainComp.clips = [.plain("a", 0, 1)] }, host = AppHost(m)
        m.start.reload()
        #expect(await ModelBench.until { m.start.all?.contains { $0.id == film.id } == true })
        var small = ExportSettings()
        (small.width, small.height) = (320, 180)
        // (All of this in one go: the export ends when the main thread has time for it.)
        m.exports.add(film, comp: film.main, small, to: ModelBench.home.appendingPathComponent("film.mp4"))
        #expect { try host.remove(film.id, who: "Robot") } throws: { $0.localizedDescription.contains("is being exported in the app and needs its files") }
        m.start.askToTrash(film.id)
        #expect(m.panels.question == nil && m.toast?.text == "“Film” is being exported and needs its files until that’s done.")
        #expect(await ModelBench.until { !m.exports.needs(film.id) })
        #expect(m.exports.finished.count == 1 && !m.exports.hasFailed && m.store.exists(film.id))
        m.start.askToTrash(film.id)
        #expect(m.panels.question != nil)
        _ = try host.remove(film.id, who: "Robot")
        #expect(!m.store.exists(film.id))
    }

    /// The file of a project was damaged while the app was closed: it shows, with why, and the last version opens.
    @Test func damagedProjectsAreShownAndRepaired() async throws {
        let m = try edited(2), id = m.project!.id
        m.close()
        m.finish()
        try Data("{\"comps\": [".utf8).write(to: m.store.file(id))
        m.start.reload()
        #expect(await ModelBench.until { m.start.broken.contains { $0.id == id } })
        #expect(m.start.all?.contains { $0.id == id } == false)
        m.start.explain(try #require(m.start.broken.first { $0.id == id }))
        try #require(m.panels.question).action()
        #expect(await ModelBench.until { m.project?.id == id })
        #expect(m.comp.clips[0].name == "2")
        #expect(await ModelBench.until { m.start.broken.isEmpty })
    }

    /// A newer version of the app has changed the project meanwhile: its file stays as it is, and the work from here goes on in a copy.
    @Test func aNewerVersionKeepsItsFile() throws {
        let m = try ModelBench.open("Newer"), id = m.project!.id, u = m.store.file(id)
        var j = try #require(JSON.parse(Data(contentsOf: u)).object)
        j["version"] = 99
        let theirs = JSON.object(j).data(pretty: true)
        try theirs.write(to: u)
        m.edit("Notes") { $0.notes = "mine" }
        #expect(m.saveNow() && m.toast?.bad == true)
        let p = try #require(m.project)
        #expect(p.id != id && p.name == "Newer Copy" && p.notes == "mine")
        #expect(try Data(contentsOf: u) == theirs && ModelBench.file(p.id).notes == "mine")
    }

    /// Its file was thrown away, or something else was written there, while the project is open.
    @Test func aFileThatIsGoneIsWrittenAgain() async throws {
        let m = try ModelBench.open("Gone"), id = m.project!.id, u = m.store.file(id)
        m.edit("Notes") { $0.notes = "mine" }
        m.saveNow()
        try FileManager.default.removeItem(at: u)
        #expect(m.store.changedByOthers(id))
        m.saveAgain()
        #expect(await ModelBench.until { !m.unsaved })
        #expect(try ModelBench.file(id).notes == "mine")
        try Data("nonsense".utf8).write(to: u)
        try FileManager.default.setAttributes([.modificationDate: Date() - 10], ofItemAtPath: u.path)
        m.saveAgain()
        #expect(await ModelBench.until { !m.unsaved })
        #expect(try ModelBench.file(id).notes == "mine")
        // What was there is in the trash folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: m.store.trash.path).contains { $0.hasPrefix("\(id) before") })
    }

    /// Some programs write into the file where it is. What is only touched, or put back as it was, is nobody's change.
    @Test func theOpenFileIsWatched() async throws {
        let m = try ModelBench.open("Watched"), id = m.project!.id, u = m.store.file(id)
        m.start.begin()
        m.edit("Name") { $0.mainComp.name = "Here" }
        m.saveNow()
        try await Task.sleep(nanoseconds: 600_000_000)
        var j = try #require(JSON.parse(Data(contentsOf: u)).object)
        j["notes"] = "from outside"
        let f = try FileHandle(forWritingTo: u)
        try f.truncate(atOffset: 0)
        try f.write(contentsOf: JSON.object(j).data(pretty: true))
        try f.close()
        #expect(await ModelBench.until { m.project?.notes == "from outside" })
        #expect(m.done.last?.who == "another program" && m.comp.name == "Here")
        let whole = try Data(contentsOf: u)
        try whole.write(to: u, options: .atomic)
        #expect(!m.store.changedByOthers(id))
        try FileManager.default.setAttributes([.modificationDate: Date() + 4000], ofItemAtPath: u.path)
        m.edit("Name") { $0.mainComp.name = "Mine" }
        #expect(m.saveNow() && m.comp.name == "Mine")
        #expect(try ModelBench.file(id).mainComp.name == "Mine")
        // Half a file: somebody may be writing it. A little later nobody is.
        try whole.prefix(whole.count / 2).write(to: u)
        m.edit("Name") { $0.mainComp.name = "Last" }
        #expect(!m.saveNow() && m.saveProblem?.contains("writing") == true && m.toast?.bad != true)
        #expect(await ModelBench.until { !m.unsaved })
        #expect(try ModelBench.file(id).mainComp.name == "Last" && m.saveProblem == nil)
        // Emptied, and nobody changes anything here.
        close(open(u.path, O_WRONLY | O_TRUNC))
        #expect(await ModelBench.until { (try? ModelBench.file(id).mainComp.name) == "Last" })
    }

    /// A project that ends the app as soon as it is opened doesn't do so for ever.
    @Test func reopeningGivesUp() async throws {
        let m = try edited(1), id = m.project!.id
        m.saveNow()
        // As if the app had started, opened it and died, twice.
        for _ in 0..<2 {
            let next = AppModel()
            next.reopen()
            #expect(next.project?.id == id)
            Saved.set("lastProject", id)
        }
        let third = AppModel()
        third.reopen()
        #expect(third.project == nil && third.toast?.buttons.first?.title == "Open It Anyway")
        try #require(third.toast?.buttons.first).run()
        #expect(third.project?.id == id)
        // After a proper end it opens as always.
        third.finish()
        Saved.set("lastProject", id)
        let fourth = AppModel()
        fourth.reopen()
        #expect(fourth.project?.id == id)
        fourth.finish()
        Saved.set("lastProject", nil)
    }

    /// The same ids are other things in another project.
    @Test func nothingGoesOnInTheNextProject() throws {
        func change(_ p: inout Project) { p.mainComp.clips = [.plain("a", 0, 4) { $0.effects = [Effect(id: "e1", type: ModelBench.effect)] }] }
        let m = try ModelBench.open("One", change), other = try ModelBench.saved("Two", m.store, change)
        var picked: [Bool] = []
        m.select("a")
        m.effect = "e1"
        m.timeline.opened = ["a"]; m.timeline.renaming = "a"
        m.timeline.curves = [PropRef("a", "opacity")]
        m.viewer.bypass = ["a"]; m.viewer.typing = "a"
        m.viewer.pick { picked.append($0 != nil) }
        m.edit("Move", gesture: "g") { $0.name = "x" }
        m.open(other.id)
        #expect(m.project?.id == other.id && m.project?.name == "Two")
        #expect(m.selection.isEmpty && m.lead == nil && m.effect == nil && m.gesture == nil && m.done.isEmpty)
        #expect(m.timeline.opened.isEmpty && m.timeline.renaming == nil && m.timeline.curves.isEmpty)
        #expect(m.viewer.bypass.isEmpty && m.viewer.typing == nil && !m.viewer.picking && picked == [false])
    }

    /// What was thrown away on the start screen comes back with ⌘Z, one after the other, the last one first.
    @Test func undoBringsProjectsBack() async throws {
        _ = NSApplication.shared
        let m = try ModelBench.open(), names = ["Thrown First", "Thrown Second"], ids = try names.map { try ModelBench.saved($0, m.store).id }
        let undo = try #require(MainMenu.build(m, AppDelegate()).items.compactMap(\.submenu).first { $0.title == "Edit" }?.items.first as? ActionItem)
        m.close()
        func there() -> [String] { (m.start.all ?? []).map(\.name).filter(names.contains).sorted() }
        m.start.reload()
        #expect(await ModelBench.until { there() == names } && !undo.ready)
        for id in ids {
            m.start.askToTrash(id)
            m.panels.question?.action()
            m.panels.question = nil
            #expect(await ModelBench.until { m.start.thrown.last?.id == id })
        }
        #expect(there().isEmpty && undo.ready)
        undo.fire()
        #expect(await ModelBench.until { there() == ["Thrown Second"] })
        undo.fire()
        #expect(await ModelBench.until { there() == names } && !undo.ready)
    }

    /// Renamed on the start screen and opened at once: the open project doesn't bring the old name back.
    @Test func renamedWhileItOpens() async throws {
        let m = try ModelBench.open(), p = try ModelBench.saved("Old", m.store)
        m.start.reload()
        #expect(await ModelBench.until { m.start.all?.contains { $0.id == p.id } ?? false })
        m.start.rename(p.id, "New")
        m.open(p.id)
        #expect(await ModelBench.until { (try? ProjectStore(folder: m.store.folder).load(p.id).name) == "New" })
        m.edit("Notes") { $0.notes = "mine" }
        m.saveNow()
        #expect(m.project?.name == "New")
        #expect(try ProjectStore(folder: m.store.folder).load(p.id).name == "New")
        // What was done here is there, or an undo away.
        if m.project?.notes != "mine" { m.undo() }
        #expect(m.project?.notes == "mine")
    }
}
