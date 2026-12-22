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
    public var description: String { "“\(id)” was changed by another program since it was opened here. Load it again, then make the change." }
    public var errorDescription: String? { description }
}

/// Projects as files: one JSON file each in `Places.projects`, next to a folder with the files they own.
/// Safe to use from several threads and several programs at once: writers take turns with a lock file.
public final class ProjectStore: @unchecked Sendable {
    public let folder: URL
    private let lock = NSLock()
    /// How each file was when it was last read or written here, to notice changes made by others.
    private var seen: [ID: Stamp] = [:]
    private var infos: [ID: (stamp: Stamp, info: ProjectInfo)] = [:]
    private var left: [ID: (remarks: [String], kept: Bool)] = [:]

    public init(folder: URL = Places.projects) { self.folder = folder }

    /// Which version of a file is on disk. Every save makes a new file, so the inode alone tells most of them apart.
    struct Stamp: Hashable {
        let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init?(_ url: URL) {
            var s = stat()
            guard stat(url.path, &s) == 0 else { return nil }
            inode = s.st_ino; size = s.st_size; seconds = s.st_mtimespec.tv_sec; nanoseconds = s.st_mtimespec.tv_nsec
        }
        var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1e9) }
    }

    // MARK: Where things are

    public func file(_ id: ID) -> URL { folder.appendingPathComponent("\(id).json") }
    public func assets(_ id: ID) -> URL { folder.appendingPathComponent("\(id).assets", isDirectory: true) }
    func history(_ id: ID) -> URL { folder.appendingPathComponent("\(id).history", isDirectory: true) }
    public var trash: URL { folder.appendingPathComponent(".trash", isDirectory: true) }

    /// Ids become file names, so they can't lead anywhere else.
    static func isID(_ id: ID) -> Bool {
        !id.isEmpty && id.count <= 120 && !id.hasPrefix(".") && id.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
    }

    public func exists(_ id: ID) -> Bool { ProjectStore.isID(id) && FileManager.default.fileExists(atPath: file(id).path) }

    // MARK: Reading

    /// Newest first. Files that can't be read are left out; `problems` says which and why.
    public func list() -> [ProjectInfo] { scan().infos.sorted { $0.modified > $1.modified } }

    /// Files in the folder that can't be opened, and why.
    public func problems() -> [(id: ID, message: String)] { scan().problems.sorted { $0.id < $1.id } }

    private func scan() -> (infos: [ProjectInfo], problems: [(id: ID, message: String)]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var out: [ProjectInfo] = [], bad: [(id: ID, message: String)] = []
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
                lock.lock(); infos[id] = (stamp, info); lock.unlock()
                out.append(info)
            } catch { bad.append((id, Show.error(error))) }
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
        lock.lock(); seen[id] = stamp; left[id] = notes.lines.isEmpty ? nil : (notes.lines, false); lock.unlock()
        return (p, data)
    }

    /// True when the file isn't the one that was last loaded or saved here.
    public func changedByOthers(_ id: ID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let s = seen[id] else { return false }
        return Stamp(file(id)) != s
    }

    // MARK: Writing

    /// Writes the file in one piece, so a crash never leaves half of one. Throws `ProjectChanged` when someone else changed the
    /// file since it was loaded here, so nobody's work is lost.
    public func save(_ project: Project) throws {
        try locked(project.id) {
            if exists(project.id) {
                lock.lock()
                let known = seen[project.id]
                lock.unlock()
                if let now = Stamp(file(project.id)), now != known {
                    // What nobody can read, and nobody is writing any more, doesn't stop this version. `write` keeps it in the trash folder.
                    guard now.date < Date() - 3, let d = try? Data(contentsOf: file(project.id)), (try? ProjectFile.decode(d, name: "")) == nil else { throw ProjectChanged(id: project.id) }
                    lock.lock(); left[project.id] = (["it couldn't be read"], false); lock.unlock()
                }
            }
            var p = project
            p.modified = Date()
            try write(ProjectFile.encode(p), id: p.id)
        }
    }

    /// Saves a new project. Throws `ProjectExists` when the id is taken.
    public func create(_ project: Project) throws {
        guard ProjectStore.isID(project.id) else { throw CommandError("“\(project.id)” can't be a project id: use letters, digits and dashes.") }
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
        if losing {
            // What couldn't be read is about to be gone for good: the file as it was goes to the trash folder.
            try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: file(id), to: trash.appendingPathComponent("\(id) before \(Int(Date().timeIntervalSince1970)).json"))
        }
        try Files.write(data, to: file(id))
        lock.lock(); seen[id] = Stamp(file(id)); lock.unlock()
    }

    /// Runs `work` while no other thread or program can change the project. Waits for its turn, at most `limit` seconds.
    /// The lock goes away by itself when a program dies.
    @discardableResult func locked<R>(_ id: ID, limit: Double = 20, _ work: () throws -> R) throws -> R {
        let dir = folder.appendingPathComponent(".locks", isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            throw CommandError("Can't write in \(folder.path): \(error.localizedDescription)")
        }
        let fd = open(dir.appendingPathComponent(id).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CommandError("Can't write in \(folder.path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        let end = Date().addingTimeInterval(limit)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            // Some network disks have no locks; working without one beats not working.
            if errno == ENOTSUP { break }
            guard Date() < end else { throw CommandError("Another program has been changing “\(id)” for \(Int(limit)) seconds. Try again in a moment.") }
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
        while [file(id), assets(id)].contains(where: { fm.fileExists(atPath: $0.path) }) { id = "\(base)-\(n)"; n += 1 }
        return id
    }

    /// Moves a project and everything that belongs to it to the trash folder, and says where it is now.
    @discardableResult public func remove(_ id: ID) throws -> URL {
        guard exists(id) else { throw ProjectMissing(id: id) }
        return try locked(id) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let fm = FileManager.default
            var to = trash.appendingPathComponent("\(id) \(f.string(from: Date()))", isDirectory: true), n = 2
            while fm.fileExists(atPath: to.path) { to = trash.appendingPathComponent("\(id) \(f.string(from: Date())) \(n)", isDirectory: true); n += 1 }
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            for u in [file(id), assets(id), history(id)] where fm.fileExists(atPath: u.path) { try fm.moveItem(at: u, to: to.appendingPathComponent(u.lastPathComponent)) }
            lock.lock(); seen[id] = nil; infos[id] = nil; lock.unlock()
            return to
        }
    }

    /// A copy with a new name, with its own copy of the files the project keeps.
    public func duplicate(_ id: ID, name: String) throws -> Project {
        var p = try load(id)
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
        do { data = try Data(contentsOf: u) } catch { throw CommandError("Can't read \(name): \(error.localizedDescription)") }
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
            throw CommandError("“\(h.name ?? name)” was made with a newer chimeraVFX (file format \(v); this one reads up to \(Project.formatVersion)). Update chimeraVFX to open it. The file was left as it is.")
        }
        do { return try d.decode(Project.self, from: data) } catch {
            throw CommandError("\(name) is damaged and can't be opened: \(data.isEmpty ? "the file is empty" : explain(error)). It was left as it is; undo brings back the last version saved by a command, if there is one.")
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

enum Files {
    /// Writes a file in one piece: after a crash or a power cut there is the old one or the new one, never half of it.
    static func write(_ data: Data, to url: URL, mode: mode_t = 0o644) throws {
        func fail() -> CommandError { CommandError("Can't write \(url.path): \(String(cString: strerror(errno)))") }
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
            guard fsync(fd) == 0 else { throw fail() }
        } catch { close(fd); unlink(temp.path); throw error }
        close(fd)
        guard rename(temp.path, url.path) == 0 else { let e = fail(); unlink(temp.path); throw e }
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
