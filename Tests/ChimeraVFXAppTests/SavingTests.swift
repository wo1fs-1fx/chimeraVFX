import AppKit
import Foundation
import SwiftUI
import Testing
import VFXAgent
import VFXCore
@testable import ChimeraVFXApp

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

    /// The same ids are other things in another project.
    @Test func nothingGoesOnInTheNextProject() throws {
        func change(_ p: inout Project) { p.mainComp.clips = [.plain("a", 0, 4) { $0.effects = [Effect(id: "e1", type: ModelBench.effect)] }] }
        let m = try ModelBench.open("One", change), other = try ModelBench.saved("Two", m.store, change)
        var picked: [Bool] = []
        m.select("a")
        m.effect = "e1"
        m.timeline.opened = ["a"]; m.timeline.renaming = "a"
        m.timeline.curves = [PropRef("a", "opacity")]
        m.viewer.bypass = "a"; m.viewer.typing = "a"
        m.viewer.pick { picked.append($0 != nil) }
        m.edit("Move", gesture: "g") { $0.name = "x" }
        m.open(other.id)
        #expect(m.project?.id == other.id && m.project?.name == "Two")
        #expect(m.selection.isEmpty && m.lead == nil && m.effect == nil && m.gesture == nil && m.done.isEmpty)
        #expect(m.timeline.opened.isEmpty && m.timeline.renaming == nil && m.timeline.curves.isEmpty)
        #expect(m.viewer.bypass == nil && m.viewer.typing == nil && !m.viewer.picking && picked == [false])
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
