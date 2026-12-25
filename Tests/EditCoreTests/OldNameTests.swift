import EditCore
import Foundation
import Testing

/// What is there from when the app was called chimeraVFX comes along, and nothing of it is ever lost or out of reach.
final class OldNameTests {
    private let fm = FileManager.default
    private let place = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("chimeraedit-names-\(UUID().uuidString)", isDirectory: true)

    init() throws { try fm.createDirectory(at: place, withIntermediateDirectories: true) }
    deinit { try? fm.removeItem(at: place) }

    private func at(_ path: String) -> URL { place.appendingPathComponent(path) }
    private func write(_ path: String, _ text: String) throws {
        try fm.createDirectory(at: at(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: at(path), atomically: true, encoding: .utf8)
    }
    private func read(_ path: String) -> String? { try? String(contentsOf: at(path), encoding: .utf8) }
    private func link(_ path: String) -> String? { try? fm.destinationOfSymbolicLink(atPath: at(path).path) }
    private var names: [String] { ((try? fm.contentsOfDirectory(atPath: place.path)) ?? []).sorted() }
    private func move(link: Bool = true) -> String { OldName.folder("new", was: "old", in: place, link: link).lastPathComponent }

    @Test func theFolderMovesOnce() throws {
        try write("old/Projects/trip.json", "{}")
        for _ in 0..<3 { #expect(move() == "new" && names == ["new", "old"] && link("old") == "new" && link("new") == nil && read("new/Projects/trip.json") == "{}") }
        // Who still knows the old place reads and writes the same files.
        try write("old/Projects/late.json", "[]")
        #expect(read("new/Projects/late.json") == "[]")
        // The new folder is taken away, to start afresh: what was there before doesn't come back, and nothing is in the way.
        try fm.removeItem(at: at("new"))
        #expect(move() == "new" && names == ["old"])
        try write("new/a", "1")
        #expect(read("old/a") == "1")
    }

    @Test func withoutALink() throws {
        try write("old/picture", "1")
        #expect(move(link: false) == "new" && names == ["new"] && read("new/picture") == "1")
        // An old app that is used again makes its own once more. Both stay.
        try write("old/picture", "2")
        #expect(move(link: false) == "new" && read("new/picture") == "1" && read("old/picture") == "2")
    }

    @Test func nothingIsMadeUp() {
        #expect(move() == "new" && move(link: false) == "new" && names == [])
    }

    @Test func neitherIsWrittenOver() throws {
        try write("old/a", "old")
        try write("new/a", "new")
        #expect(move() == "new" && read("old/a") == "old" && read("new/a") == "new" && link("old") == nil)
    }

    @Test func anEmptyFolderMakesRoom() throws {
        try write("old/a", "1")
        try fm.createDirectory(at: at("new"), withIntermediateDirectories: true)
        #expect(move() == "new" && read("new/a") == "1" && link("old") == "new")
    }

    /// The app was opened once before the folder came back from a backup, and Finder looked in.
    @Test func whatTheAppMakesByItselfMakesRoom() throws {
        try write("old/a", "1")
        try write("new/.DS_Store", "x")
        try write("new/Projects/.DS_Store", "x")
        #expect(move() == "new" && read("new/a") == "1" && link("old") == "new")
        // One project is enough to stay.
        try fm.removeItem(at: at("old"))
        try write("old/a", "2")
        try write("new/Projects/mine.json", "{}")
        #expect(move() == "new" && read("new/Projects/mine.json") == "{}" && read("old/a") == "2" && read("new/a") == "1")
    }

    /// Somebody keeps their projects on another disk, and all that is in the new folder is the link to them. That is theirs.
    @Test func aLinkOfTheirOwnStays() throws {
        try write("old/a", "1")
        try write("disk/mine.json", "{}")
        try fm.createDirectory(at: at("new"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: at("new/Projects").path, withDestinationPath: at("disk").path)
        for _ in 0..<2 { #expect(move() == "new" && link("new/Projects") == at("disk").path && read("new/Projects/mine.json") == "{}" && read("old/a") == "1") }
    }

    /// Somebody keeps the folder on another disk, with a link to it.
    @Test func aLinkElsewhereComesAlong() throws {
        try write("disk/a", "1")
        try fm.createSymbolicLink(atPath: at("old").path, withDestinationPath: at("disk").path)
        #expect(move() == "new" && link("new") == at("disk").path && link("old") == "new" && read("new/a") == "1" && read("old/a") == "1" && read("disk/a") == "1")
        // The disk isn't there now: nothing changes.
        try fm.moveItem(at: at("disk"), to: at("gone"))
        #expect(move() == "new" && link("new") == at("disk").path)
    }

    /// And the disk isn't connected when the new app is opened for the first time.
    @Test func theDiskIsNotThereYet() throws {
        try write("disk/a", "1")
        try fm.createSymbolicLink(atPath: at("old").path, withDestinationPath: at("disk").path)
        try fm.moveItem(at: at("disk"), to: at("gone"))
        #expect(move() == "old" && names == ["gone", "old"])
        try fm.moveItem(at: at("gone"), to: at("disk"))
        #expect(move() == "new" && read("new/a") == "1" && link("old") == "new")
    }

    /// Both are there, and the old one may not be opened (a sandbox, or its permissions): the new one is ours all the same.
    @Test func theOldOneIsClosed() throws {
        try write("old/a", "old")
        try write("new/a", "new")
        chmod(at("old").path, 0)
        #expect(move() == "new" && read("new/a") == "new")
        chmod(at("old").path, 0o755)
        #expect(move() == "new" && read("old/a") == "old" && read("new/a") == "new")
    }

    @Test func interruptedHalfway() throws {
        try write("old/a", "1")
        try fm.createSymbolicLink(atPath: at("new").path, withDestinationPath: "new")
        #expect(move() == "new" && read("new/a") == "1" && link("old") == "new")
    }

    /// An agent in a sandbox may read and not write: then everything is where it was.
    @Test func whereNothingMayBeWritten() throws {
        try write("old/a", "1")
        chmod(place.path, 0o555)
        #expect(move() == "old" && move(link: false) == "old" && names == ["old"])
        chmod(place.path, 0o755)
        #expect(move() == "new" && read("new/a") == "1")
    }

    /// The app and several agents start at the same time while a copy of the old app is open.
    @Test func manyAtOnce() throws {
        for n in 0..<60 {
            let parent = at("\(n)"), file = parent.appendingPathComponent("old/Projects/trip.json").path
            try write("\(n)/old/Projects/trip.json", "{}")
            let over = NSLock(), start = DispatchSemaphore(value: 0), ended = DispatchGroup()
            var isOver = false, misses = 0, looks = 0
            Thread { [fm] in
                ended.enter(); start.signal()
                while true {
                    if !fm.fileExists(atPath: file) { misses += 1 }
                    looks += 1
                    over.lock(); let o = isOver; over.unlock()
                    if o { break }
                }
                ended.leave()
            }.start()
            start.wait()
            let places = Together<URL>()
            DispatchQueue.concurrentPerform(iterations: 8) { _ in places.add(OldName.folder("new", was: "old", in: parent)) }
            over.lock(); isOver = true; over.unlock()
            ended.wait()
            #expect(places.all.allSatisfy { $0.lastPathComponent == "new" } && read("\(n)/new/Projects/trip.json") == "{}" && link("\(n)/old") == "new" && link("\(n)/new") == nil)
            #expect(misses == 0, "gone for a moment, \(misses) of \(looks) times")
        }
    }
    private final class Together<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [T] = []
        func add(_ t: T) { lock.lock(); list.append(t); lock.unlock() }
        var all: [T] { lock.lock(); defer { lock.unlock() }; return list }
    }

    @Test func variables() {
        defer { unsetenv("CHIMERAVFX_TRIAL"); unsetenv("CHIMERAEDIT_TRIAL") }
        #expect(Env["TRIAL"] == nil)
        setenv("CHIMERAVFX_TRIAL", "before", 1)
        #expect(Env["TRIAL"] == "before")
        setenv("CHIMERAEDIT_TRIAL", "now", 1)
        #expect(Env["TRIAL"] == "now")
        setenv("CHIMERAEDIT_TRIAL", "", 1)
        #expect(Env["TRIAL"] == "before")
        setenv("CHIMERAVFX_TRIAL", "", 1)
        #expect(Env["TRIAL"] == nil)
    }

    /// A copy in a project's folder still knows what it was made from.
    @Test func notes() throws {
        try write("a.mov", "1")
        let u = at("a.mov"), text = "/Volumes/Clips/a.mov"
        #expect(FileNote.read("from", of: u) == "" && FileNote.read("from", of: at("nothing")) == "")
        setxattr(u.path, "engineering.chimera.vfx.from", text, text.utf8.count, 0, 0)
        #expect(FileNote.read("from", of: u) == text)
        Places.note(u, from: URL(fileURLWithPath: "/b.mov"))
        #expect(Places.origins(of: u) == [text, "/b.mov"] && FileNote.read("from", of: u) == text + "\n/b.mov")
    }
}
