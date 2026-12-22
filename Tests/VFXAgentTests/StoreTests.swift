import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// Project files: whole or not at all, never lost, never overwritten by accident.
@Lane4 struct StoreTests {
    private func store() -> ProjectStore { ProjectStore(folder: Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true)) }
    private func project(_ id: ID, _ name: String = "A") -> Project { Project(id: id, name: name, width: 640, height: 360) }

    @Test func aProjectHasAShortDescription() {
        #expect(ProjectInfo(Project(id: "a", name: "A", width: 1080, height: 1920)).height == 1920)
    }

    @Test func savesAndLoadsAProject() throws {
        let s = store()
        var p = project("a", "Été in Rome")
        p.notes = "Line one\nLine “two” / \\ \u{1F600}"
        try s.create(p)
        #expect(try s.load("a").notes == p.notes)
        #expect(s.list().map(\.name) == ["Été in Rome"])
        #expect(throws: ProjectExists.self) { try s.create(p) }
        #expect(throws: ProjectMissing.self) { try s.load("b") }
        #expect(throws: ProjectMissing.self) { try s.load("../a") }
        #expect(throws: (any Error).self) { try s.create(project("../evil")) }
        #expect(throws: (any Error).self) { try s.create(project("")) }
    }

    @Test func aSaveNeverWritesOverSomeoneElsesWork() throws {
        let a = store(), b = ProjectStore(folder: a.folder)
        try a.create(project("a"))
        var mine = try a.load("a"), other = try b.load("a")
        #expect(!a.changedByOthers("a"))
        other.name = "Other"
        try b.save(other)
        #expect(a.changedByOthers("a"))
        mine.name = "Mine"
        #expect(throws: ProjectChanged.self) { try a.save(mine) }
        #expect(try b.load("a").name == "Other")
        mine = try a.load("a")
        mine.name = "Mine"
        try a.save(mine)
        try a.save(mine)
        #expect(try b.load("a").name == "Mine")
        // A file nobody has read here isn't written over either.
        #expect(throws: ProjectChanged.self) { try ProjectStore(folder: a.folder).save(mine) }
    }

    /// Someone broke the file of a project that is open: the good version can be saved, the broken one is kept.
    @Test func aBrokenFileDoesntStopSaving() throws {
        let s = store(), broken = Data("{ \"name\": \"Half".utf8)
        try s.create(project("a"))
        try broken.write(to: s.file("a"))
        // It may be half written at this moment.
        #expect(throws: ProjectChanged.self) { try s.save(project("a", "Mine")) }
        try FileManager.default.setAttributes([.modificationDate: Date() - 10], ofItemAtPath: s.file("a").path)
        try s.save(project("a", "Mine"))
        #expect(try s.load("a").name == "Mine")
        let kept = try FileManager.default.contentsOfDirectory(at: s.trash, includingPropertiesForKeys: nil)
        #expect(try kept.map { try Data(contentsOf: $0) } == [broken])
    }

    @Test func damagedFilesAreReportedAndLeftAlone() throws {
        let s = store()
        try s.create(project("good"))
        let whole = try Data(contentsOf: s.file("good")), half = Data(whole.prefix(whole.count / 2))
        try half.write(to: s.file("half"))
        try Data().write(to: s.file("empty"))
        try Data("[\"some\", \"other\", \"file\"]".utf8).write(to: s.file("odd"))
        #expect(s.list().map(\.id) == ["good"])
        let bad = s.problems()
        #expect(bad.map(\.id) == ["empty", "half", "odd"])
        #expect(bad[0].message.contains("empty"))
        #expect(bad[1].message.contains("damaged"))
        let host = FileHost(store: s)
        #expect(throws: (any Error).self) { try host.edit("half", who: "t") { p in p.name = "X"; return ((), "x") } }
        #expect(throws: (any Error).self) { try s.save(project("half")) }
        #expect(try Data(contentsOf: s.file("half")) == half)
    }

    /// 0/0 somewhere must not keep all the rest from being saved.
    @Test func numbersThatArentAnyCanBeSaved() throws {
        for x in [Double.nan, .infinity, -.infinity] {
            let s = store()
            var p = project("a"), k = Clip(id: "c1", kind: .video, name: "Take", start: 0, duration: 2)
            p.media = [MediaItem(id: "m1", name: "Take", kind: .video, path: "/a.mov", duration: x, fps: x)]
            p.media[0].bpm = x; p.media[0].beats = [x, 1]
            k.media = "m1"; k.speed = x; k.sourceIn = x
            k.transitionIn = Transition(type: "crossfade", duration: x)
            k.props = ["opacity": Prop(.number(x), keys: [Keyframe(0, .number(x)), Keyframe(1, 2)]), "position": Prop(.point(Vec2(x, 1)))]
            p.comps[0].clips = [k]
            p.comps[0].shutter = x; p.comps[0].fps = x
            try s.create(p)
            let q = try s.load("a"), c = q.mainComp
            #expect(c.clips.map(\.name) == ["Take"] && c.rate.value == 30 && q.media[0].duration == 0 && c.clips[0].prop("opacity").keys.count == 2)
        }
    }

    @Test func aNewerFormatIsRefusedPolitely() throws {
        let s = store()
        try s.create(project("a", "Future"))
        var j = try JSON.parse(try Data(contentsOf: s.file("a"))).object ?? [:]
        j["version"] = .num(Project.formatVersion + 1)
        j["comps"] = "something nobody knows yet"
        let data = JSON.object(j).data(pretty: false)
        try data.write(to: s.file("a"))
        do { _ = try s.load("a"); Issue.record("it was opened") } catch {
            #expect("\(error)".contains("newer chimeraVFX"))
            #expect("\(error)".contains("“Future”"))
        }
        #expect(try Data(contentsOf: s.file("a")) == data)
    }

    @Test func idsComeFromNamesAndAreNeverTaken() throws {
        let s = store()
        #expect(s.freeID("Trip to Rome") == "trip-to-rome")
        try s.create(project("trip-to-rome"))
        #expect(s.freeID("Trip to Rome") == "trip-to-rome-2")
        #expect(ProjectStore.isID(s.freeID("///")))
        #expect(ProjectStore.isID(s.freeID("日本")))
        #expect(ProjectStore.isID(s.freeID(String(repeating: "long ", count: 90))))
        // Files a deleted project left behind don't end up in a new one.
        try FileManager.default.createDirectory(at: s.assets("old"), withIntermediateDirectories: true)
        #expect(s.freeID("old") == "old-2")
    }

    @Test func aRenamedFileIsTheProjectOfItsName() throws {
        let s = store()
        try s.create(project("a"))
        try FileManager.default.copyItem(at: s.file("a"), to: s.file("copy"))
        #expect(try s.load("copy").id == "copy")
        #expect(Set(s.list().map(\.id)) == ["a", "copy"])
    }

    @Test func removedProjectsGoToTheTrashWithTheirFiles() throws {
        let s = store()
        try s.create(project("a"))
        try FileManager.default.createDirectory(at: s.assets("a"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: s.assets("a").appendingPathComponent("x.txt"))
        try FileHost(store: s).edit("a", who: "t") { p in p.name = "B"; return ((), "Rename") }
        let to = try s.remove("a")
        #expect(!s.exists("a"))
        #expect(s.list().isEmpty)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: to.path)) == ["a.json", "a.assets", "a.history"])
        #expect(throws: ProjectMissing.self) { try s.remove("a") }
    }

    @Test func aCopyHasItsOwnFiles() throws {
        let s = store()
        try s.create(project("a"))
        try FileManager.default.createDirectory(at: s.assets("a"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: s.assets("a").appendingPathComponent("x.txt"))
        let p = try s.duplicate("a", name: "A second")
        #expect(p.id == "a-second")
        #expect(FileManager.default.fileExists(atPath: s.assets("a-second").appendingPathComponent("x.txt").path))
    }

    /// Also when the original names a file in its own folder with the full path: that one goes when the original goes.
    @Test func aCopyDoesntNeedTheOriginal() throws {
        let b = try Bench.trip()
        try FileManager.default.createDirectory(at: b.store.assets("trip"), withIntermediateDirectories: true)
        let u = b.store.assets("trip").appendingPathComponent("x.png")
        try Data("x".utf8).write(to: u)
        try b.engine.host.edit("trip", who: "t") { p in p.media = [MediaItem(id: "m1", name: "x", kind: .image, path: u.path), MediaItem(id: "m2", name: "y", kind: .image, path: "/y.png")]; return ((), "Import") }
        #expect(try b.store.duplicate("trip", name: "One").media.map(\.path) == ["asset:x.png", "/y.png"])
        b.ok(["op": "duplicate_project", "name": "Two"])
        #expect(try b.store.load("two").media.map(\.path) == ["asset:x.png", "/y.png"])
        // A folder that can't be copied leaves no copy without its files.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: u.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path) }
        #expect(throws: (any Error).self) { try b.store.duplicate("trip", name: "Three") }
        #expect(!b.store.exists("three") && !FileManager.default.fileExists(atPath: b.store.assets("three").path))
    }

    /// A project file from another Mac or a backup, with the folder of its files beside it.
    @Test func takesInAProjectFromElsewhere() throws {
        let there = store(), here = store()
        var p = project("a", "Trip")
        p.media = [MediaItem(id: "m1", name: "x", kind: .image, path: "asset:x.png")]
        try there.create(p)
        try FileManager.default.createDirectory(at: there.assets("a"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: there.assets("a").appendingPathComponent("x.png"))
        #expect(try here.take(there.file("a")).id == "trip")
        #expect(try here.take(there.file("a")).id == "trip-2")
        #expect(FileManager.default.fileExists(atPath: here.assets("trip-2").appendingPathComponent("x.png").path) && there.exists("a"))
        // One of its own is only opened.
        #expect(try here.take(here.file("trip")).id == "trip" && here.list().count == 2)
        // Any other JSON file isn't one.
        let other = there.folder.appendingPathComponent("package.json")
        try Data("{\"name\": \"web\", \"version\": 1}".utf8).write(to: other)
        #expect(throws: CommandError.self) { try here.take(other) }
    }

    // MARK: Undo

    /// An agent that was told about c1 must not find something else under that name after an undo.
    @Test func undoneIDsAreNotGivenOutAgain() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a"), who: "t")
        func add() throws -> ID { try h.edit("a", who: "t") { p in let id = p.newID("c"); p.name += id; return (id, "Add \(id)") } }
        let one = try add(), two = try add()
        _ = try h.undo("a", redo: false, who: "t")
        _ = try h.undo("a", redo: false, who: "t")
        #expect(try ![one, two].contains(add()))
        // Taking an id and doing nothing with it is no change.
        let n = History(s.history("a")).list().count
        try h.edit("a", who: "t") { p in (p.newID("c"), "Nothing") }
        #expect(History(s.history("a")).list().count == n)
    }

    @Test func undoAndRedoWalkThroughTheChanges() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        #expect(try h.undo("a", redo: false, who: "t") == nil)
        for i in 1...3 { try h.edit("a", who: "t") { p in p.name = String(i); return ((), "Name \(i)") } }
        #expect(try h.undo("a", redo: false, who: "t") == "Name 3")
        #expect(try h.undo("a", redo: false, who: "t") == "Name 2")
        #expect(try s.load("a").name == "1")
        #expect(try h.undo("a", redo: true, who: "t") == "Name 2")
        #expect(try s.load("a").name == "2")
        // Another change ends the line that was undone.
        try h.edit("a", who: "t") { p in p.name = "X"; return ((), "Name X") }
        #expect(try h.undo("a", redo: true, who: "t") == nil)
        #expect(try h.undo("a", redo: false, who: "t") == "Name X")
        #expect(try s.load("a").name == "2")
        #expect(try h.undo("a", redo: false, who: "t") == "Name 2")
        #expect(try h.undo("a", redo: false, who: "t") == "Name 1")
        #expect(try h.undo("a", redo: false, who: "t") == nil)
        #expect(try s.load("a").name == "0")
    }

    @Test func changesFromElsewhereArePartOfTheHistory() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        try h.edit("a", who: "t") { p in p.name = "1"; return ((), "Name 1") }
        var p = try s.load("a")
        p.name = "by hand"
        try s.save(p)
        // The last change wasn't a command's: it says so instead of throwing it away.
        #expect(throws: (any Error).self) { try h.undo("a", redo: false, who: "t") }
        #expect(try s.load("a").name == "by hand")
        try h.edit("a", who: "t") { p in p.name = "2"; return ((), "Name 2") }
        #expect(try h.undo("a", redo: false, who: "t") == "Name 2")
        #expect(try s.load("a").name == "by hand")
        #expect(try h.undo("a", redo: false, who: "t") == "Changes in the app or by hand")
        #expect(try s.load("a").name == "1")
    }

    @Test func theHistoryStaysSmall() throws {
        let s = store(), h = FileHost(store: s)
        var p = project("a")
        p.edit(p.mainComp.id) { c in for i in 0..<200 { c.clips.append(Clip(id: "c\(i)", kind: .solid, name: "Clip \(i)", lane: 1, start: Double(i), duration: 1)) } }
        try h.create(p, who: "t")
        for i in 0..<40 { try h.edit("a", who: "t") { p in p.name = String(i); return ((), "Name \(i)") } }
        let folder = s.history("a"), files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count == History.limit)
        let bytes = try files.reduce(0) { try $0 + Data(contentsOf: folder.appendingPathComponent($1)).count }, one = try Data(contentsOf: s.file("a")).count
        #expect(bytes < one * 4, "\(bytes) bytes for \(files.count) versions of \(one)")
        for _ in 0..<(History.limit - 1) { #expect(try h.undo("a", redo: false, who: "t") != nil) }
        #expect(try h.undo("a", redo: false, who: "t") == nil)
        #expect(try s.load("a").name == "9")
    }

    @Test func undoRepairsADamagedFile() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        try h.edit("a", who: "t") { p in p.name = "1"; return ((), "Name 1") }
        try Data("{\"half\": ".utf8).write(to: s.file("a"))
        #expect(throws: (any Error).self) { try s.load("a") }
        #expect(try h.undo("a", redo: false, who: "t")?.contains("damage") == true)
        #expect(try s.load("a").name == "1")
    }

    @Test func aChangeThatThrowsOrDoesNothingLeavesNoTrace() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        let before = try Data(contentsOf: s.file("a"))
        #expect(throws: (any Error).self) { try h.edit("a", who: "t") { (p: inout Project) -> (Void, String) in p.name = "X"; throw CommandError("no") } }
        try h.edit("a", who: "t") { (_: inout Project) -> (Void, String) in ((), "nothing") }
        #expect(try Data(contentsOf: s.file("a")) == before)
        #expect(try h.undo("a", redo: false, who: "t") == nil)
    }

    // MARK: Several at once

    @Test func parallelWritersLoseNothing() throws {
        let folder = store().folder
        try ProjectStore(folder: folder).create(project("a"))
        // Each with a store of its own, as separate programs have.
        DispatchQueue.concurrentPerform(iterations: 8) { n in
            let h = FileHost(store: ProjectStore(folder: folder))
            for i in 0..<10 {
                do { try h.edit("a", who: "w\(n)") { p in p.edit(p.mainComp.id) { $0.markers.append(Marker(id: "\(n)-\(i)", t: Double(i))) }; return ((), "Marker") } } catch { Issue.record(error) }
            }
        }
        #expect(try ProjectStore(folder: folder).load("a").mainComp.markers.count == 80)
        // Nothing half-written is left over.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".json.") }.isEmpty)
    }

    @Test func onlyOneOfManyMakesAProject() throws {
        let folder = store().folder, lock = NSLock(), new = project("a")
        var made = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if (try? ProjectStore(folder: folder).create(new)) != nil { lock.lock(); made += 1; lock.unlock() }
        }
        #expect(made == 1)
    }

    @Test func aLockThatIsNeverGivenBackIsReported() throws {
        let s = store()
        try s.create(project("a"))
        let other = ProjectStore(folder: s.folder), inside = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0), over = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { try? other.locked("a") { inside.signal(); go.wait() }; over.signal() }
        inside.wait()
        do { try s.locked("a", limit: 0.2) { Issue.record("it was let in") } } catch { #expect("\(error)".contains("Try again")) }
        go.signal()
        over.wait()
        try s.locked("a", limit: 0.2) {}
    }
}
