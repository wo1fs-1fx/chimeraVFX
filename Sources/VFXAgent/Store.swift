import Foundation
import VFXCore

/// There is no project with this id.
public struct ProjectMissing: Error, CustomStringConvertible, LocalizedError {
    public let id: ID
    public var description: String { "There is no project “\(id)”." }
    public var errorDescription: String? { description }
}

/// Another project has this id already.
public struct ProjectExists: Error, CustomStringConvertible, LocalizedError {
    public let id: ID
    public var description: String { "There already is a project “\(id)”." }
    public var errorDescription: String? { description }
}

/// Someone else changed the file since it was read here. Load it again before saving.
public struct ProjectChanged: Error, CustomStringConvertible, LocalizedError {
    public let id: ID
    /// It can't be read: somebody may be in the middle of writing it.
    public var isHalf = false
    public var description: String {
        isHalf ? "Another program is writing “\(id)” at the moment. Try again in a few seconds." : "“\(id)” was changed by another program since it was opened here. Load it again, then make the change."
    }
    public var errorDescription: String? { description }
}

/// A file that no project can be read from, and why. It is never written over before a copy of it is in the trash folder.
public struct Unreadable: Error, CustomStringConvertible, LocalizedError {
    /// The project's name, or its file's when that can't be read either.
    public let name: String
    /// A chimeraVFX that is newer than this one made it: nothing is wrong with it.
    public let isNewer: Bool
    public let why: String
    public var description: String {
        isNewer ? "“\(name)” was made with a newer chimeraVFX (\(why)). Update chimeraVFX to open it. The file was left as it is." :
            "\(name) is damaged and can't be opened: \(why). It was left as it is; undo brings back the last version that was kept, if there is one."
    }
    public var errorDescription: String? { description }
}

/// A project in the folder that can't be opened.
public struct ProjectProblem: Hashable, Sendable, Identifiable {
    public let id: ID
    public let name: String
    public let isNewer: Bool
    public let why: String
    public let modified: Date
    /// The last version that was kept: what `repair` brings back.
    public let last: Version?

    /// For agents: what is wrong and what helps.
    var text: String {
        if isNewer { return Unreadable(name: name, isNewer: true, why: why).description }
        return "\(id).json is damaged and can't be opened: \(why). It was left as it is. " +
            (last.map { "undo brings back how it was \(Show.ago($0.head.at)), versions lists everything that was kept." } ?? "No earlier version of it was kept.")
    }
}

/// Projects as files: one JSON file each in `Places.projects`, next to a folder with the files they own and one with earlier versions.
/// Safe to use from several threads and several programs at once: writers take turns with a lock file.
public final class ProjectStore: @unchecked Sendable {
    public let folder: URL
    private let lock = NSLock()
    /// How each file was when it was last read or written here, to notice changes made by others.
    private var seen: [ID: (stamp: Stamp, hash: String)] = [:]
    private var infos: [ID: Known] = [:]
    private var left: [ID: (remarks: [String], kept: Bool)] = [:]
    /// What led to what is in a file, and when a version of it was last kept here (in seconds of the clock that never jumps).
    private var last: [ID: (what: String, who: String, kept: Double)] = [:]
    private var swept = false
    /// Where the descriptions are kept for the next program: with them a list of a hundred projects is there at once, without reading them all.
    private let index: URL?
    private var hasIndex = false

    public convenience init() { self.init(folder: Places.projects, index: Places.caches.appendingPathComponent(".projects.json")) }
    public init(folder: URL, index: URL? = nil) { self.folder = folder; self.index = index }

    /// Which version of a file is on disk. Every save makes a new file, so the inode alone tells most of them apart.
    struct Stamp: Hashable, Codable {
        let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init?(_ url: URL) {
            var s = stat()
            guard stat(url.path, &s) == 0 else { return nil }
            inode = s.st_ino; size = s.st_size; seconds = s.st_mtimespec.tv_sec; nanoseconds = s.st_mtimespec.tv_nsec
        }
        var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1e9) }
    }

    /// The description of a file as it was at that moment, and which version of this app found it.
    private struct Known: Codable { let stamp: Stamp; let info: ProjectInfo; var by = About.version }

    // MARK: Where things are

    public func file(_ id: ID) -> URL { folder.appendingPathComponent("\(id).json") }
    public func assets(_ id: ID) -> URL { folder.appendingPathComponent("\(id).assets", isDirectory: true) }
    func history(_ id: ID) -> URL { folder.appendingPathComponent("\(id).history", isDirectory: true) }
    public var trash: URL { folder.appendingPathComponent(".trash", isDirectory: true) }

    /// Ids become file names, so they can't lead anywhere else. (Copies that the Finder or a cloud drive made have spaces and more in theirs.)
    static func isID(_ id: ID) -> Bool {
        !id.isEmpty && id.utf8.count <= 240 && !id.hasPrefix(".") && !id.unicodeScalars.contains { $0 == "/" || $0.value < 32 || $0.value == 127 }
    }
    /// What new ones are made of.
    static func isPlain(_ id: ID) -> Bool { isID(id) && id.count <= 120 && id.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) } }

    public func exists(_ id: ID) -> Bool { ProjectStore.isID(id) && FileManager.default.fileExists(atPath: file(id).path) }

    // MARK: Reading

    /// Newest first. Files that can't be read are left out; `problems` says which and why.
    public func list() -> [ProjectInfo] { scan().infos.sorted { $0.modified > $1.modified } }

    /// Files in the folder that can't be opened, and why.
    public func problems() -> [ProjectProblem] { scan().problems.sorted { $0.id < $1.id } }

    /// Both at once.
    public func scan() -> (infos: [ProjectInfo], problems: [ProjectProblem]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var out: [ProjectInfo] = [], bad: [ProjectProblem] = [], isNew = false
        lock.lock()
        if !hasIndex, let index {
            hasIndex = true
            let old = FileManager.default.contents(atPath: index.path).flatMap { try? JSONDecoder().decode([ID: Known].self, from: $0) } ?? [:]
            infos.merge(old.filter { $0.value.by == About.version }) { mine, _ in mine }
        }
        lock.unlock()
        for n in names where n.hasSuffix(".json") && !n.hasPrefix(".") {
            let id = String(n.dropLast(5))
            guard let stamp = Stamp(file(id)) else { continue }
            lock.lock()
            let known = infos[id]
            lock.unlock()
            if let known, known.stamp == stamp { out.append(known.info); continue }
            do {
                var p = try ProjectFile.decode(try Data(contentsOf: file(id)), name: n)
                p.id = id
                var info = ProjectInfo(p)
                // Undo brings back old files with old dates inside; when the file was written is what counts.
                info.modified = stamp.date
                lock.lock(); infos[id] = Known(stamp: stamp, info: info); lock.unlock()
                out.append(info)
                isNew = true
            } catch {
                let e = error as? Unreadable ?? Unreadable(name: n, isNewer: false, why: Show.error(error))
                let last = History(history(id)).list().last
                bad.append(ProjectProblem(id: id, name: e.name == n ? last?.head.name ?? id : e.name, isNewer: e.isNewer, why: e.why, modified: stamp.date, last: last))
            }
        }
        if isNew, let index {
            let ids = Set(out.map(\.id))
            lock.lock()
            infos = infos.filter { ids.contains($0.key) }
            let all = try? JSONEncoder().encode(infos)
            lock.unlock()
            try? FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? all?.write(to: index, options: .atomic)
        }
        return (out, bad)
    }

    public func load(_ id: ID) throws -> Project { try read(id).project }

    /// What was left out or put right when a project was last read here: mistakes in files written by hand.
    public func remarks(_ id: ID) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return left[id]?.remarks ?? []
    }

    /// The project and the bytes it was read from.
    func read(_ id: ID) throws -> (project: Project, data: Data) {
        guard exists(id) else { throw ProjectMissing(id: id) }
        let stamp = Stamp(file(id))
        let data: Data
        do { data = try Data(contentsOf: file(id)) } catch { throw CommandError("Can't read \(file(id).path): \(error.localizedDescription)") }
        let notes = ReadingNotes()
        var p = try ProjectFile.decode(data, name: "\(id).json", notes: notes)
        // The file name is the id, also when someone copied or renamed the file.
        p.id = id
        lock.lock(); seen[id] = stamp.map { ($0, History.hash(data)) }; last[id] = nil; left[id] = notes.lines.isEmpty ? nil : (notes.lines, false); lock.unlock()
        return (p, data)
    }

    /// True when there is something else in the file than what was last loaded or saved here.
    public func changedByOthers(_ id: ID) -> Bool {
        lock.lock(); let was = seen[id]; lock.unlock()
        guard let was else { return false }
        guard let now = Stamp(file(id)) else { return true }
        // (Copied, brought back or only touched, it says the same as before.)
        guard now == was.stamp || (try? Data(contentsOf: file(id))).map(History.hash) == was.hash else { return true }
        lock.lock(); seen[id]?.stamp = now; lock.unlock()
        return false
    }

    // MARK: Writing

    /// Writes the file in one piece, so a crash never leaves half of one. Throws `ProjectChanged` when someone else changed the
    /// file since it was loaded here, so nobody's work is lost. `what` led to this state, and `who` when it was an agent. Waits so many seconds for
    /// other programs to be done with the file.
    public func save(_ project: Project, what: String = "", who: String = "", patience: Double = 20) throws {
        guard ProjectStore.isID(project.id) else { throw CommandError("“\(project.id)” can't be a project id.") }
        try locked(project.id, limit: patience) {
            let id = project.id, now = Stamp(file(id))
            lock.lock()
            let known = seen[id], note = last[id]
            lock.unlock()
            if let now, now != known?.stamp, case let there = try Data(contentsOf: file(id)), History.hash(there) != known?.hash {
                do { _ = try ProjectFile.decode(there, name: id); throw ProjectChanged(id: id) } catch let e as Unreadable {
                    // What nobody can read, and nobody is writing at this moment, doesn't stop this version. `write` keeps it in the trash folder.
                    guard !e.isNewer, abs(now.date.timeIntervalSinceNow) > 3 else { throw e.isNewer ? e : ProjectChanged(id: id, isHalf: true) }
                    lock.lock(); left[id] = (["it couldn't be read"], false); lock.unlock()
                }
            }
            // The file as it was until now is a version to go back to: after opening it, then every ten minutes, and when an agent takes over.
            let up = ProcessInfo.processInfo.systemUptime, rest = note.map { up - $0.kept } ?? .infinity
            let old = rest > 600 || rest > 60 && note?.who.isEmpty ?? true && !who.isEmpty ? try? Data(contentsOf: file(id)) : nil
            var p = project
            p.modified = Date()
            try write(ProjectFile.encode(p), id: id)
            if let old, let now { keep(old, id, what: note?.what ?? "", who: note?.who ?? "", at: now.date) }
            lock.lock(); last[id] = (what, who, old == nil ? note?.kept ?? up : up); lock.unlock()
        }
    }

    /// Saves a new project. Throws `ProjectExists` when the id is taken.
    public func create(_ project: Project) throws {
        guard ProjectStore.isPlain(project.id) else { throw CommandError("“\(project.id)” can't be a project id: use letters, digits and dashes.") }
        try locked(project.id) {
            guard !exists(project.id) else { throw ProjectExists(id: project.id) }
            try write(ProjectFile.encode(project), id: project.id)
        }
    }

    /// Call inside `locked`.
    func write(_ data: Data, id: ID) throws {
        lock.lock()
        let losing = left[id]?.kept == false
        left[id]?.kept = true
        lock.unlock()
        // What couldn't be read is about to be gone for good: the file as it was goes to the trash folder.
        if losing { try? FileManager.default.copyItem(at: file(id), to: aside("\(id) before", ".json")) }
        try Files.write(data, to: file(id))
        lock.lock(); seen[id] = Stamp(file(id)).map { ($0, History.hash(data)) }; let first = !swept; swept = true; lock.unlock()
        if first { Files.sweep(folder); Files.sweep(Places.home) }
    }

    private func aside(_ name: String, _ ending: String = "") -> URL { Files.aside(name, ending, in: trash) }

    // MARK: Earlier versions

    /// What there is to go back to, newest first.
    public func versions(_ id: ID) -> [Version] { ProjectStore.isID(id) ? History(history(id)).list().reversed() : [] }

    public func version(_ v: Version, of id: ID) throws -> Project {
        var p = try ProjectFile.decode(try History(history(id)).data(v), name: "This version")
        p.id = id
        return p
    }

    /// Keeps what is in the file now, for when it is closed: whatever happens to the file later, this is still there.
    public func keep(_ id: ID) {
        guard exists(id) else { return }
        _ = try? locked(id, limit: 2) {
            guard let now = Stamp(file(id)), let d = try? Data(contentsOf: file(id)) else { return }
            lock.lock(); let note = last[id]; lock.unlock()
            keep(d, id, what: note?.what ?? "", who: note?.who ?? "", at: now.date)
        }
    }

    /// Keeps a state that isn't in the file any more.
    public func keep(_ p: Project, what: String, who: String = "") {
        _ = try? locked(p.id, limit: 2) { keep(try ProjectFile.encode(p), p.id, what: what, who: who, at: p.modified) }
    }

    /// (The project itself is safe already: a full disk only costs the version.) A project without anything in it is no loss.
    private func keep(_ d: Data, _ id: ID, what: String, who: String, at: Date) {
        guard let p = try? ProjectFile.decode(d, name: id), !p.media.isEmpty || p.comps.contains(where: { !$0.clips.isEmpty }) else { return }
        try? History(history(id)).keep(d, p, who: who, what: what, at: at)
    }

    /// Brings back the last version of a project whose file is damaged. The damaged file goes to the trash folder.
    @discardableResult public func repair(_ id: ID) throws -> (version: Version, damaged: URL) { try locked(id) { try repaired(id) } }

    /// Call inside `locked`.
    func repaired(_ id: ID) throws -> (version: Version, damaged: URL) {
        let h = History(history(id))
        for v in h.list().reversed() {
            // (Whatever damaged the file may have been at the versions, too.)
            guard let d = try? h.data(v), (try? ProjectFile.decode(d, name: id)) != nil else { continue }
            let to = aside("\(id) damaged", ".json")
            try FileManager.default.moveItem(at: file(id), to: to)
            try write(d, id: id)
            return (v, to)
        }
        throw CommandError("There is no earlier version of “\(id)” that could be brought back.")
    }

    /// Throws away for good what has been in the trash folder for two months.
    public func emptyTrash() {
        let all = (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? []
        for u in all {
            // (A date from before there was a chimeraVFX is from a clock that was wrong.)
            guard let d = try? u.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate, d < Date() - 60 * 86400, d > Date(timeIntervalSince1970: 1_760_000_000) else { continue }
            try? FileManager.default.removeItem(at: u)
        }
    }

    /// Runs `work` while no other thread or program can change the project. Waits for its turn, at most `limit` seconds.
    /// The lock goes away by itself when a program dies.
    @discardableResult func locked<R>(_ id: ID, limit: Double = 20, _ work: () throws -> R) throws -> R {
        let dir = folder.appendingPathComponent(".locks", isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            throw (error as NSError).code == NSFileWriteOutOfSpaceError ? CommandError("\(Files.full): can't write in \(folder.path).") : CommandError("Can't write in \(folder.path): \(error.localizedDescription)")
        }
        let fd = open(dir.appendingPathComponent(id).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Files.failure("in \(folder.path)") }
        defer { close(fd) }
        // (By the clock that never jumps.)
        let end = ProcessInfo.processInfo.systemUptime + limit
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            // Some network disks have no locks; working without one beats not working.
            if errno == ENOTSUP { break }
            guard ProcessInfo.processInfo.systemUptime < end else { throw CommandError("Another program has been changing “\(id)” for \(Int(limit)) seconds. Try again in a moment.") }
            usleep(UInt32.random(in: 1000...6000))
        }
        return try work()
    }

    // MARK: Whole projects

    /// A free id made from a name.
    public func freeID(_ name: String) -> ID {
        let base = Slug.make(name)
        var id = base, n = 2
        let fm = FileManager.default
        while parts(id).contains(where: { fm.fileExists(atPath: $0.path) }) { id = "\(base)-\(n)"; n += 1 }
        return id
    }

    /// Everything that belongs to a project.
    private func parts(_ id: ID) -> [URL] { [file(id), assets(id), history(id)] }

    /// A project that was removed: where its parts were, and where they are now.
    public struct Removed: Sendable {
        public let id: ID, name: String
        let parts: [(was: URL, now: URL)]
        /// In words, for an agent.
        public let place: String
    }

    /// Moves a project and everything that belongs to it to the Trash. (With a home of its own, as in tests, to the trash folder there.)
    @discardableResult public func remove(_ id: ID) throws -> Removed {
        guard exists(id) else { throw ProjectMissing(id: id) }
        let name = (try? load(id).name) ?? id, finder = ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"]?.isEmpty ?? true
        return try locked(id) {
            let fm = FileManager.default, to = finder ? nil : aside(id)
            if let to { try fm.createDirectory(at: to, withIntermediateDirectories: true) }
            var done: [(was: URL, now: URL)] = []
            do {
                for u in parts(id) where fm.fileExists(atPath: u.path) {
                    if let n = to?.appendingPathComponent(u.lastPathComponent) { try fm.moveItem(at: u, to: n); done.append((u, n)) } else {
                        var n: NSURL?
                        try fm.trashItem(at: u, resultingItemURL: &n)
                        done.append((u, n as URL? ?? u))
                    }
                }
            } catch { for d in done { try? fm.moveItem(at: d.now, to: d.was) }; throw error }
            lock.lock(); seen[id] = nil; infos[id] = nil; last[id] = nil; lock.unlock()
            return Removed(id: id, name: name, parts: done, place: to?.path ?? "the Trash")
        }
    }

    /// Puts a removed project back. It gets another id when there is a new one with the old id by now.
    @discardableResult public func bringBack(_ r: Removed) throws -> ID {
        let fm = FileManager.default, id = parts(r.id).contains { fm.fileExists(atPath: $0.path) } ? freeID(r.name) : r.id
        for p in r.parts { try fm.moveItem(at: p.now, to: folder.appendingPathComponent(id + p.was.lastPathComponent.dropFirst(r.id.count))) }
        // (The folder they were in goes when it is empty.)
        if let u = r.parts.first?.now.deletingLastPathComponent(), u.deletingLastPathComponent() == trash { rmdir(u.path) }
        return id
    }

    /// A copy with a new name, with its own copy of the files the project keeps.
    public func duplicate(_ id: ID, name: String) throws -> Project { try duplicate(load(id), name: name) }
    /// The same of a project as it is here, whatever its file is like.
    public func duplicate(_ project: Project, name: String) throws -> Project {
        var p = project
        let id = p.id
        p.name = name
        p.created = Date()
        p.modified = p.created
        ownFiles(&p)
        while true {
            p.id = freeID(name)
            do { try create(p) } catch is ProjectExists { continue }
            break
        }
        try copyFiles(from: id, to: p.id)
        return p
    }

    /// Takes in a project file from somewhere else, another Mac or a backup, with the folder of its own files beside it. What lies there
    /// stays as it is. One that is a project here already is just that one.
    public func take(_ u: URL) throws -> Project {
        let name = "“\(u.lastPathComponent)”", id = u.deletingPathExtension().lastPathComponent, there = ProjectStore(folder: u.deletingLastPathComponent())
        if there.folder.standardizedFileURL.path == folder.standardizedFileURL.path { return try load(id) }
        let data: Data
        data = try Places.read(u, most: 500_000_000)
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], top["comps"] != nil else { throw CommandError("\(name) is not a chimeraVFX project.") }
        var p = try ProjectFile.decode(data, name: name)
        p.modified = Date()
        while true {
            p.id = freeID(p.name)
            do { try create(p) } catch is ProjectExists { continue }
            break
        }
        try copyFiles(of: there, from: id, to: p.id)
        return p
    }

    /// Before a project is copied: files in its own folder that were written down with their full paths would still be looked for there.
    func ownFiles(_ p: inout Project) {
        let own = assets(p.id).path + "/"
        for i in p.media.indices where p.media[i].path.hasPrefix(own) { p.media[i].path = "asset:" + p.media[i].path.dropFirst(own.count) }
    }

    /// After that. When it can't be done (a full disk), the copy goes again: one without its pictures is worse than none.
    func copyFiles(of store: ProjectStore? = nil, from: ID, to id: ID) throws {
        let fm = FileManager.default, own = (store ?? self).assets(from)
        guard fm.fileExists(atPath: own.path) else { return }
        do { try fm.copyItem(at: own, to: assets(id)) } catch {
            for u in [file(id), assets(id)] { try? fm.removeItem(at: u) }
            throw error
        }
    }
}

/// How a project is written down.
enum ProjectFile {
    static func encode(_ p: Project) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // 0/0 somewhere must not keep all the rest from being saved.
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "0", negativeInfinity: "0", nan: "0")
        return try e.encode(p)
    }

    /// Throws what is wrong with a file and what can be done, in words people understand.
    /// `notes` gets what could be left out or put right.
    static func decode(_ data: Data, name: String, notes: ReadingNotes? = nil) throws -> Project {
        struct Head: Decodable { var version: Int?; var name: String? }
        let d = JSONDecoder()
        d.userInfo[ReadingNotes.key] = notes
        d.dateDecodingStrategy = .custom { x in
            let s = try x.singleValueContainer().decode(String.self)
            return ISO.date(s) ?? fine.date(from: s) ?? .distantPast
        }
        if let h = try? d.decode(Head.self, from: data), let v = h.version, v > Project.formatVersion {
            throw Unreadable(name: h.name ?? name, isNewer: true, why: "file format \(v); this one reads up to \(Project.formatVersion)")
        }
        do { return try d.decode(Project.self, from: data) } catch {
            throw Unreadable(name: name, isNewer: false, why: data.isEmpty ? "the file is empty" : explain(error))
        }
    }

    nonisolated(unsafe) private static let fine: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// What a decoding error means and where it is: "comps › 0 › clips › 3: “start” is missing".
    static func explain(_ error: Error) -> String { ReadingNotes.explain(error) }
}

public enum Files {
    /// How the message begins when there is no room.
    public static let full = "The disk is full"
    static func failure(_ place: String) -> CommandError {
        CommandError(errno == ENOSPC || errno == EDQUOT ? "\(full): can't write \(place). Nothing was changed." : "Can't write \(place): \(String(cString: strerror(errno)))")
    }

    /// Writes a file in one piece: after a crash or a power cut there is the old one or the new one, never half of it.
    static func write(_ data: Data, to url: URL, mode: mode_t = 0o644) throws {
        func fail() -> CommandError { failure(url.path) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(getpid()).\(UInt32.random(in: 0...UInt32.max))")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode)
        guard fd >= 0 else { throw fail() }
        do {
            try data.withUnsafeBytes { raw in
                var done = 0
                while done < raw.count {
                    let n = Darwin.write(fd, raw.baseAddress?.advanced(by: done), raw.count - done)
                    if n < 0 { if errno == EINTR { continue }; throw fail() }
                    done += n
                }
            }
            // The disk writes it before the new name, also when the power goes. (Not every disk knows how; then in its own order.)
            guard fcntl(fd, F_BARRIERFSYNC) == 0 || fsync(fd) == 0 else { throw fail() }
        } catch { close(fd); unlink(temp.path); throw error }
        close(fd)
        guard rename(temp.path, url.path) == 0 else { let e = fail(); unlink(temp.path); throw e }
    }

    /// A free place in a trash folder: “trip damaged 2026-01-31 08.30.00.json”.
    static func aside(_ name: String, _ ending: String, in trash: URL) -> URL {
        let f = DateFormatter(), fm = FileManager.default
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        try? fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let base = "\(name) \(f.string(from: Date()))"
        var to = trash.appendingPathComponent(base + ending), n = 2
        while fm.fileExists(atPath: to.path) { to = trash.appendingPathComponent("\(base) \(n)\(ending)"); n += 1 }
        return to
    }

    /// Clears away what `write` left of files in a folder when its program was killed in the middle. (Another Mac may be writing in a shared folder.)
    static func sweep(_ folder: URL) {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where n.hasPrefix(".") {
            let parts = n.split(separator: "."), u = folder.appendingPathComponent(n)
            guard parts.count > 2, UInt32(parts[parts.count - 1]) != nil, let id = pid_t(parts[parts.count - 2]), id > 0, kill(id, 0) != 0, errno == ESRCH,
                  let d = try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date, abs(d.timeIntervalSinceNow) > 60 else { continue }
            unlink(u.path)
        }
    }

    /// Runs work that a permission dialog or a sleeping disk can hold up, and stops waiting for it after a while.
    static func patiently<T>(_ what: String, limit: Double = 25, _ work: @escaping @Sendable () throws -> T) throws -> T {
        let box = Late<Result<T, Error>>(), done = DispatchSemaphore(value: 0)
        let t = Thread { box.value = Result { try work() }; done.signal() }
        t.stackSize = 2 << 20
        t.start()
        guard done.wait(timeout: .now() + limit) == .success, let r = box.value else {
            throw CommandError("Reading \(what) is taking longer than \(Int(limit)) seconds. macOS may be asking for permission to use that folder: answer the dialog on the screen, then try again.")
        }
        return try r.get()
    }
}

/// A result that another thread brings later.
final class Late<T>: @unchecked Sendable { var value: T? }
