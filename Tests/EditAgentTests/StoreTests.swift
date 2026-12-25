@testable import EditAgent
import EditCore
import Foundation
import Testing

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

    /// A file that was changed is another one, also where dates are coarse or numbers of files come again (sticks, servers).
    @Test func whatIsInTheFileCounts() throws {
        let s = store()
        try s.create(project("a", "One"))
        #expect(try s.load("a").name == "One")
        let f = s.file("a"), before = try FileManager.default.attributesOfItem(atPath: f.path), was = ProjectStore.Stamp(f)
        let text = try String(contentsOf: f, encoding: .utf8), h = try FileHandle(forWritingTo: f)
        #expect(text.contains("\"One\""))
        try h.write(contentsOf: Data(text.replacingOccurrences(of: "\"One\"", with: "\"Uno\"").utf8))
        try h.close()
        var t = [timespec(tv_sec: was!.seconds, tv_nsec: was!.nanoseconds), timespec(tv_sec: was!.seconds, tv_nsec: was!.nanoseconds)]
        #expect(utimensat(AT_FDCWD, f.path, &t, 0) == 0 && ProjectStore.Stamp(f) == was && before[.size] as? Int == text.utf8.count)
        #expect(try s.load("a").name == "Uno")
    }

    /// The next program knows what is in the files that haven't changed, without reading them.
    @Test func theListIsKept() throws {
        let folder = Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true), index = folder.appendingPathComponent("index/Projects.json")
        func next() -> ProjectStore { ProjectStore(folder: folder, index: index) }
        try next().create(project("a", "One"))
        try next().create(project("b", "Two"))
        #expect(Set(next().list().map(\.name)) == ["One", "Two"])
        // (The same with another name in it: the name can only come from there.)
        let kept = try String(contentsOf: index, encoding: .utf8)
        try kept.replacingOccurrences(of: "\"One\"", with: "\"Uno\"").write(to: index, atomically: true, encoding: .utf8)
        #expect(Set(next().list().map(\.name)) == ["Uno", "Two"])
        var p = try next().load("a")
        p.name = "Three"
        let s = next()
        _ = try s.load("a")
        try s.save(p)
        try FileManager.default.removeItem(at: s.file("b"))
        #expect(next().list().map(\.name) == ["Three"])
        // Nonsense in it does no harm.
        try Data("[1, 2".utf8).write(to: index)
        #expect(next().list().map(\.name) == ["Three"])
    }

    /// What somebody works on right now isn't written to that list after every step. When it has been left alone, it is.
    @Test func theListTakesInWhatRests() throws {
        let folder = Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true), index = folder.appendingPathComponent("index/Projects.json"), fm = FileManager.default
        func next() -> ProjectStore { ProjectStore(folder: folder, index: index) }
        try next().create(project("a", "One"))
        #expect(next().list().count == 1 && !fm.fileExists(atPath: index.path))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -120)], ofItemAtPath: next().file("a").path)
        #expect(next().list().count == 1 && fm.fileExists(atPath: index.path))
    }

    /// Agents can work for weeks without anybody opening the app. What can be made again and nobody needs goes all the same, once a day.
    @Test func whatNobodyNeedsGoes() throws {
        let fm = FileManager.default, caches = Bench.home.appendingPathComponent("Caches", isDirectory: true)
        let s = ProjectStore(folder: Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true), index: caches.appendingPathComponent("\(UUID().uuidString).json"))
        func put(_ name: String, days: Double = 0) throws -> URL {
            let u = caches.appendingPathComponent(name)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: u)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400 * days)], ofItemAtPath: u.path)
            return u
        }
        let old = try put("Sound/old.pcm", days: 8), new = try put("Sound/new.pcm", days: 6), gone = try put("Posters/gone.jpg"), mine = try put("Posters/mine.v2.jpg"), wave = try put("Waves/old.wave", days: 8)
        _ = try put(".tidied", days: 1.1)
        try s.create(project("mine.v2"))
        #expect([old, new, gone, mine, wave].map { fm.fileExists(atPath: $0.path) } == [false, true, false, true, true])
        // Not again on the same day.
        let next = try put("Sound/old.pcm", days: 8)
        try s.save(s.load("mine.v2"))
        #expect(fm.fileExists(atPath: next.path))
        // A store of somebody else's, a backup for example, says nothing about what the person has.
        _ = try put(".tidied", days: 2)
        try store().create(project("b"))
        #expect(fm.fileExists(atPath: next.path) && fm.fileExists(atPath: mine.path))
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
        #expect(bad[0].why.contains("empty") && bad.allSatisfy { !$0.isNewer && $0.last == nil })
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
            #expect("\(error)".contains("newer chimeraEDIT"))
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
        let r = try s.remove("a")
        #expect(!s.exists("a"))
        #expect(s.list().isEmpty)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: r.place)) == ["a.json", "a.assets", "a.history"])
        #expect(throws: ProjectMissing.self) { try s.remove("a") }
        // It comes back whole, also when there is a new one with its id by now.
        try s.create(project("a", "New"))
        #expect(try s.bringBack(r) == "b")
        #expect(try s.load("b").name == "B" && s.load("a").name == "New" && s.versions("b").count == 2 && s.versions("a").isEmpty)
        #expect(FileManager.default.fileExists(atPath: s.assets("b").appendingPathComponent("x.txt").path) && !FileManager.default.fileExists(atPath: r.place))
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

    /// The place from before the new name is a link to ours: what somebody names by it is what lies here. The same goes for any other link.
    @Test func theOldPlaceIsTheSame() throws {
        let b = try Bench.trip(), fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent("chimeraedit-places-\(UUID().uuidString)"), file = place.appendingPathComponent("trip.assets/x.png")
        defer { try? fm.removeItem(at: place) }
        for folder in [Places.projects, b.store.folder] {
            try fm.createDirectory(at: folder.appendingPathComponent("trip.assets"), withIntermediateDirectories: true)
            try? fm.removeItem(at: place)
            try fm.createSymbolicLink(at: place, withDestinationURL: folder)
            try Data("x".utf8).write(to: file)
            #expect(Places.path(file, project: "trip") == (folder == Places.projects ? "asset:x.png" : file.path) && Places.path(file, project: "a") == file.path)
        }
        try b.engine.host.edit("trip", who: "t") { p in p.media = [MediaItem(id: "m1", name: "x", kind: .image, path: file.path)]; return ((), "Import") }
        #expect(try b.store.duplicate("trip", name: "One").media.map(\.path) == ["asset:x.png"])
        let n = b.store.list().count
        #expect(try b.store.take(place.appendingPathComponent("trip.json")).id == "trip" && b.store.list().count == n)
        // What was made with ChimeraFX is still one's own, also in a folder that somebody chose for it all.
        let looks = Places.home.appendingPathComponent("ChimeraFX", isDirectory: true)
        try? fm.removeItem(at: looks)
        try fm.createDirectory(at: looks.appendingPathComponent("chimeraVFX"), withIntermediateDirectories: true)
        #expect(fm.fileExists(atPath: Places.chimeraFX.appendingPathComponent("chimeraEDIT").path) && !fm.fileExists(atPath: looks.appendingPathComponent("chimeraVFX").path))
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
        // Who takes back the work of somebody else hears whose it was.
        #expect(try h.undo("a", redo: false, who: "bob") == "Name X (by t)")
        #expect(try s.load("a").name == "2")
        #expect(try h.undo("a", redo: false, who: "t") == "Name 2")
        #expect(try h.undo("a", redo: false, who: "t") == "Name 1")
        #expect(try h.undo("a", redo: false, who: "t") == nil)
        #expect(try s.load("a").name == "0")
    }

    /// Two agents on one project: whoever takes back what the other one did last is told whose it was.
    @Test func undoNamesAnotherAgent() throws {
        let h = FileHost(store: store())
        try h.create(project("a", "0"), who: "Ada")
        for (i, who) in ["Ada", "Bob"].enumerated() { try h.edit("a", who: who) { p in p.name = String(i + 1); return ((), "Name \(i + 1)") } }
        #expect(try h.undo("a", redo: false, who: "Ada") == "Name 2 (by Bob)")
        #expect(try h.undo("a", redo: true, who: "Bob") == "Name 2")
        #expect(try h.undo("a", redo: false, who: "Bob") == "Name 2")
        #expect(try h.undo("a", redo: false, who: "Ada") == "Name 1")
    }

    /// A step without a name is “a change”, whoever made it.
    @Test func undoOfAStepWithoutAName() throws {
        let b = try Bench.colors()
        for who in ["tester", "Bob"] {
            try b.engine.host.edit("trip", who: who) { p in p.name = who; return ((), "") }
            let r = b.ok(["op": "undo"])
            #expect(r.message.hasPrefix("Undid: a change"), "\(r.message)")
        }
    }

    /// An agent that tries out a lot and takes it back again can still undo what it did before.
    @Test func manyTriesLeaveTheWayBackOpen() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        for i in 1...12 { try h.edit("a", who: "t") { p in p.name = String(i); return ((), "Name \(i)") } }
        for i in 1...(History.steps + 9) {
            try h.edit("a", who: "t") { p in p.name = "try \(i)"; return ((), "Try \(i)") }
            #expect(try h.undo("a", redo: false, who: "t") == "Try \(i)")
        }
        for i in (1...12).reversed() { #expect(try h.undo("a", redo: false, who: "t") == "Name \(i)") }
        #expect(try s.load("a").name == "0" && s.versions("a").count <= History.steps * 2)
    }

    /// What a person did can't be taken back by a command. It is a version to go back to.
    @Test func undoStopsAtTheWorkOfPeople() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        try h.edit("a", who: "t") { p in p.name = "1"; return ((), "Name 1") }
        var p = try s.load("a")
        p.name = "by hand"
        try s.save(p)
        #expect(throws: (any Error).self) { try h.undo("a", redo: false, who: "t") }
        #expect(try s.load("a").name == "by hand")
        try h.edit("a", who: "t") { p in p.name = "2"; return ((), "Name 2") }
        #expect(try h.undo("a", redo: false, who: "t") == "Name 2")
        #expect(throws: (any Error).self) { try h.undo("a", redo: false, who: "t") }
        #expect(try s.load("a").name == "by hand")
        // Another line of changes: the one before it is no longer brought back with redo, but it is still there.
        try h.edit("a", who: "t") { p in p.name = "3"; return ((), "Name 3") }
        #expect(try h.undo("a", redo: true, who: "t") == nil)
        #expect(try s.versions("a").map { try s.version($0, of: "a").name } == ["3", "2", "by hand", "1", "0"])
        #expect(s.versions("a").map(\.head.what) == ["Name 3", "Name 2", "", "Name 1", ""])
    }

    /// A person works on it with the app: what is in the file is kept when it was just opened, and when it is closed.
    @Test func savingKeepsVersions() throws {
        let s = store()
        func names() throws -> [String] { try s.versions("a").map { try s.version($0, of: "a").name } }
        try s.save(project("a", "empty"))
        #expect(s.versions("a").isEmpty)
        var p = try s.load("a")
        p.mainComp.clips = [Clip(id: "c1", kind: .solid, name: "x", start: 0, duration: 2)]
        for n in ["1", "2", "3"] { p.name = n; try s.save(p, what: "Name \(n)") }
        #expect(try names() == [], "there was nothing in it")
        s.keep("a"); s.keep("a")
        #expect(try names() == ["3"] && s.versions("a")[0].head.what == "Name 3" && s.versions("a")[0].head.clips == 1 && s.versions("a")[0].head.duration == 2)
        // The next time it is opened, somebody has changed it in between.
        try FileHost(store: ProjectStore(folder: s.folder)).edit("a", who: "t") { p in p.name = "4"; return ((), "Name 4") }
        p = try s.load("a")
        for n in ["5", "6"] { p.name = n; try s.save(p) }
        #expect(try names() == ["4", "3"])
        p.name = "never saved"
        s.keep(p, what: "Lost")
        #expect(try names() == ["never saved", "4", "3"] && s.load("a").name == "6")
    }

    /// Many versions over a long time: the last ones are all there, of the older ones fewer and fewer, for each who made them.
    @Test func olderVersionsAreFewer() throws {
        let s = store(), h = History(s.history("a")), start = Date() - 100 * 86400
        for n in 0..<400 {
            let p = project("a", "\(n)")
            try h.keep(try ProjectFile.encode(p), p, who: n % 3 == 0 ? "" : "Robot", what: "\(n)", at: start + Double(n) * 21600)
        }
        let all = h.list(), ages = all.map { Date().timeIntervalSince($0.head.at) / 86400 }
        #expect(all.suffix(History.steps).map(\.head.what) == (400 - History.steps..<400).map(String.init))
        #expect(all.count < 180 && ages.contains { $0 > 60 } && all.contains { $0.head.who.isEmpty && Date().timeIntervalSince($0.head.at) > 86400 * 30 }, "\(all.count) versions")
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.number < $1.number && $0.head.at < $1.head.at })
    }

    /// Copies that the Finder or a cloud drive made have spaces and brackets in their names.
    @Test func copiesMadeByOthersOpen() throws {
        let s = store()
        try s.create(project("a"))
        for n in ["a copy", "a 2", "a (conflicted copy, Mac's)", "Ä-é"] {
            try FileManager.default.copyItem(at: s.file("a"), to: s.file(n))
            var p = try s.load(n)
            p.name = n
            try s.save(p)
            #expect(try s.load(n).name == n)
        }
        #expect(s.list().count == 5)
        for n in ["../a", ".a", "a/b", "", "a\0b", "a\nb"] { #expect(!s.exists(n)); #expect(throws: (any Error).self) { try s.save(project(n)) } }
    }

    /// Writers that were killed leave half a file behind. The next one clears it away, but not what somebody is writing at this moment.
    @Test func leftoversAreClearedAway() throws {
        let s = store(), fm = FileManager.default
        try s.create(project("a"))
        func left(_ n: String, _ age: Double) throws { let u = s.folder.appendingPathComponent(n); try Data("x".utf8).write(to: u); try fm.setAttributes([.modificationDate: Date() - age], ofItemAtPath: u.path) }
        // (No process has this number: the largest is 99998.)
        try left(".a.json.123456.42", 100); try left(".b.json.123456.42", 5); try left(".c.json.\(getpid()).42", 100); try left(".d.json", 100)
        let t = ProjectStore(folder: s.folder)
        try t.save(try t.load("a"))
        #expect(Set(try fm.contentsOfDirectory(atPath: s.folder.path)) == ["a.json", ".locks", ".b.json.123456.42", ".c.json.\(getpid()).42", ".d.json"])
    }

    @Test func theHistoryStaysSmall() throws {
        let s = store(), h = FileHost(store: s)
        var p = project("a")
        p.edit(p.mainComp.id) { c in for i in 0..<200 { c.clips.append(Clip(id: "c\(i)", kind: .solid, name: "Clip \(i)", lane: 1, start: Double(i), duration: 1)) } }
        try h.create(p, who: "t")
        for i in 0..<40 { try h.edit("a", who: "t") { p in p.name = String(i); return ((), "Name \(i)") } }
        let folder = s.history("a"), files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count <= History.steps + 2)
        let bytes = try files.reduce(0) { try $0 + Data(contentsOf: folder.appendingPathComponent($1)).count }, one = try Data(contentsOf: s.file("a")).count
        #expect(bytes < one * 4, "\(bytes) bytes for \(files.count) versions of \(one)")
        var n = 0
        while try h.undo("a", redo: false, who: "t") != nil { n += 1 }
        #expect(try n >= History.steps - 1 && s.load("a").name == "\(39 - n)")
    }

    @Test func undoRepairsADamagedFile() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "0"), who: "t")
        try h.edit("a", who: "t") { p in p.name = "1"; return ((), "Name 1") }
        try Data("{\"half\": ".utf8).write(to: s.file("a"))
        #expect(throws: (any Error).self) { try s.load("a") }
        #expect(s.problems().first?.last?.head.what == "Name 1")
        #expect(try h.undo("a", redo: false, who: "t")?.contains("damage") == true)
        #expect(try s.load("a").name == "1")
        // The last version is damaged as well: then it is the one before. And with none at all the file stays as it is.
        try Data().write(to: s.file("a"))
        try Data("x".utf8).write(to: s.history("a").appendingPathComponent("\(s.versions("a")[0].number)"))
        #expect(try s.repair("a").version.head.what == "" && s.load("a").name == "0")
        try FileManager.default.removeItem(at: s.history("a"))
        try Data("[1".utf8).write(to: s.file("a"))
        #expect(throws: (any Error).self) { try s.repair("a") }
        #expect(try Data(contentsOf: s.file("a")) == Data("[1".utf8))
    }

    /// An agent hears what is wrong with a damaged project instead of that there is none, and brings it back.
    @Test func agentsRepairDamagedProjects() throws {
        for back in [["op": "undo", "project": "trip"], ["op": "versions", "project": "trip", "restore": 3]] as [JSON] {
            let b = try Bench.colors()
            try Data("{\"half\": ".utf8).write(to: b.store.file("trip"))
            for op in ["read_project", "add_markers", "render_frame"] {
                let r = b.engine.run(["op": .string(op), "project": "Trip", "at": 1], who: "t")
                #expect(!r.ok && r.message.contains("trip.json is damaged") && r.message.contains("undo brings back"), "\(r.message)")
            }
            let all = b.engine.run(["op": "list_projects"], who: "t")
            #expect(all.message.contains("None of the projects can be opened") && all.warnings.contains { $0.contains("trip.json is damaged") }, "\(all.message) \(all.warnings)")
            #expect(b.engine.run(["op": "versions", "project": "trip"], who: "t").message.contains("Earlier versions of trip"))
            let r = b.engine.run(back, who: "t")
            #expect(try r.ok && b.comp.clips.count == (back["restore"] == nil ? 6 : 2), "\(r.message)")
            #expect(b.store.problems().isEmpty)
        }
    }

    /// The version in the example was what is there now, and the undo that was promised after it took back real work.
    @Test func goingBackLeadsSomewhere() throws {
        let b = try Bench.trip()
        for w in ["One", "Two"] { b.ok(["op": "add_text", "text": .string(w), "duration": 2]) }
        let list = b.ok(["op": "versions"]).message
        #expect(list.contains(#"3 is how it is now. To go back to one: {"op": "versions", "project": "trip", "restore": 2}."#), "\(list)")
        #expect(b.ok(["op": "versions", "restore": 3]).message == "Nothing was changed: the project is like version 3 now.")
        b.ok(["op": "versions", "restore": 2])
        #expect(try b.comp.clips.count == 1)
        b.ok(["op": "undo"])
        #expect(try b.comp.clips.count == 2)
    }

    /// A file that a newer version of the app wrote in the meantime: it is neither written over nor taken for a damaged one.
    @Test func newerFilesAreLeftAlone() throws {
        let s = store(), h = FileHost(store: s)
        try h.create(project("a", "Old"), who: "t")
        try h.edit("a", who: "t") { p in p.notes = "x"; return ((), "Notes") }
        let mine = try s.load("a"), new = Data("{\"version\": \(Project.formatVersion + 1), \"name\": \"New\"}".utf8)
        try new.write(to: s.file("a"))
        for date in [Date(), Date() - 1000, Date() + 86400] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: s.file("a").path)
            #expect(throws: Unreadable.self) { try s.save(mine) }
            #expect(throws: (any Error).self) { try h.undo("a", redo: false, who: "t") }
        }
        #expect(try Data(contentsOf: s.file("a")) == new && s.problems().first?.isNewer == true)
        // A damaged one from the future (the clock was wrong) doesn't stop anybody.
        try Data("{".utf8).write(to: s.file("a"))
        try FileManager.default.setAttributes([.modificationDate: Date() + 86400], ofItemAtPath: s.file("a").path)
        try s.save(mine)
        #expect(try s.load("a").name == "Old")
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

    /// Setting something to what it is makes no version. What counts is what the file says, where numbers have fewer places.
    @Test func whatIsTheSameOnceItIsSaved() throws {
        let b = try Bench.full(), p = try b.project
        func with(_ change: (inout Comp) -> Void) -> Project { var q = p; q.edit("main", change); return q }
        func written(_ p: Project) -> JSON { var q = p; (q.counter, q.modified, q.log) = (0, Date(timeIntervalSince1970: 0), []); return JSON.from(q) }
        let i = try #require(p.mainComp.clips.firstIndex { !$0.effects.isEmpty })
        for (n, isSame, q) in [("nothing", true, p), ("less than is written", true, with { $0.clips[i].start += 1e-11; $0.clips[i].props["opacity"] = 100.00000001 }), ("time", false, with { $0.clips[i].start += 0.01 }), ("effect", false, with { $0.clips[i].effects.removeAll() }),
                               ("order", false, with { $0.clips.swapAt(0, 1) }), ("one less", false, with { $0.clips.removeLast() }), ("marker", false, with { $0.markers[0].t += 0.1 }), ("size", false, with { $0.width += 2 })] {
            var was = p
            if n == "less than is written" { was.edit("main") { $0.clips[i].props["opacity"] = 100 } }
            #expect(q.isSaved(as: was) == isSame && (written(q) == written(was)) == isSame, "\(n)")
        }
        // The beats of a song, found once more: the same places, other ids.
        #expect(p.mainComp.markers.contains { $0.kind == .beat } && with { c in for k in c.markers.indices where c.markers[k].kind == .beat { c.markers[k].id += "x" } }.isSaved(as: p))
    }
}
