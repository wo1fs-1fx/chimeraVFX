import CryptoKit
import Foundation
import VFXCore

/// Commands work on the project files directly: for when the app is closed.
public final class FileHost: CommandHost, @unchecked Sendable {
    public let store: ProjectStore
    public init(store: ProjectStore = ProjectStore()) { self.store = store }

    public func projects() throws -> [ProjectInfo] { store.list() }
    public func load(_ id: ID) throws -> Project { fresh(try store.load(id), History(store.history(id))) }
    public func remarks(_ id: ID) -> [String] { store.remarks(id) }

    @discardableResult public func edit<R>(_ id: ID, who: String, _ change: (inout Project) throws -> (R, String)) throws -> R {
        guard store.exists(id) else { throw ProjectMissing(id: id) }
        return try store.locked(id) {
            let old = try store.read(id), history = History(store.history(id))
            var p = fresh(old.project, history)
            let (r, what) = try change(&p)
            // A command that changes nothing leaves no undo step.
            guard !p.same(as: old.project) else { return r }
            p.modified = Date()
            p.note(who, what)
            let new = try ProjectFile.encode(p)
            // First the history: should this stop halfway, the project is still as it was.
            try history.add(before: old.data, after: new, who: who, what: what, counter: p.counter)
            try store.write(new, id: id)
            return r
        }
    }

    /// Ids that were given out before an undo aren't given out again.
    private func fresh(_ project: Project, _ history: History) -> Project {
        var p = project
        p.counter = max(p.counter, history.list().compactMap(\.head.counter).max() ?? 0)
        return p
    }

    public func create(_ project: Project, who: String) throws {
        var p = project
        if p.log.isEmpty { p.note(who, "Created the project") }
        try store.create(p)
    }

    public func remove(_ id: ID) throws { try store.remove(id) }

    public func undo(_ id: ID, redo: Bool, who: String) throws -> String? {
        guard store.exists(id) else { throw ProjectMissing(id: id) }
        return try store.locked(id) {
            let h = History(store.history(id)), versions = h.list()
            let data = try Data(contentsOf: store.file(id))
            guard let now = versions.lastIndex(where: { $0.head.hash == History.hash(data) }) else {
                if !redo, let last = versions.last, (try? ProjectFile.decode(data, name: id)) == nil {
                    // The file is damaged: put it aside and go back to the last version that was saved here.
                    let aside = store.trash.appendingPathComponent("\(id) damaged \(Int(Date().timeIntervalSince1970)).json")
                    try FileManager.default.createDirectory(at: store.trash, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: store.file(id), to: aside)
                    try store.write(try h.data(last), id: id)
                    return "the damage to the file (the damaged one is now \(aside.path))"
                }
                if versions.isEmpty || redo { return nil }
                throw CommandError("“\(id)” was last changed in the app or by hand, not by a command, so there is nothing here to undo. Open the project in the app to undo that.")
            }
            let to = redo ? now + 1 : now - 1
            guard versions.indices.contains(to) else { return nil }
            try store.write(try h.data(versions[to]), id: id)
            return versions[max(now, to)].head.what
        }
    }

    public var open: OpenState? { nil }

    public func show(project: ID?, comp: ID?, time: Double?, select: [ID]?) throws {
        throw CommandError("The chimeraVFX app isn't open, so there is no screen to show it on. Open it with: open -a chimeraVFX. To see a frame without the app use render_frame.")
    }
}

/// The last versions of a project: a folder with one small compressed file for each. Where we are in it is found by comparing
/// the project file with the versions, so nothing can get out of step.
struct History {
    struct Head: Codable {
        /// The change that led to this version.
        var what: String
        var who: String
        var at: Date
        /// SHA-256 of the project file.
        var hash: String
        /// The last number given out for an id.
        var counter: Int?
    }
    struct Version { let url: URL; let number: Int; let head: Head }

    static let limit = 31
    let folder: URL
    init(_ folder: URL) { self.folder = folder }

    static func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Oldest first.
    func list() -> [Version] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { n -> Version? in
            let u = folder.appendingPathComponent(n)
            // The head is one line of JSON at the start; the rest isn't needed to find a version.
            guard let i = Int(n), let f = try? FileHandle(forReadingFrom: u), let d = try? f.read(upToCount: 4096), let end = d.firstIndex(of: 10),
                  let h = try? JSONDecoder().decode(Head.self, from: d[..<end]) else { return nil }
            return Version(url: u, number: i, head: h)
        }.sorted { $0.number < $1.number }
    }

    func data(_ v: Version) throws -> Data {
        let d = try Data(contentsOf: v.url)
        guard let end = d.firstIndex(of: 10), let x = try? (Data(d[(end + 1)...]) as NSData).decompressed(using: .lzfse) as Data, History.hash(x) == v.head.hash else {
            throw CommandError("The saved version “\(v.head.what)” is damaged and can't be brought back.")
        }
        return x
    }

    /// Notes a change. What was undone before it is gone, as in every undo menu.
    func add(before: Data, after: Data, who: String, what: String, counter: Int? = nil) throws {
        var versions = list(), next = (versions.last?.number ?? 0) + 1
        if let i = versions.lastIndex(where: { $0.head.hash == History.hash(before) }) {
            for v in versions[(i + 1)...] { try? FileManager.default.removeItem(at: v.url) }
            versions = Array(versions[...i])
        } else {
            versions.append(try write(next, before, who: "", what: versions.isEmpty ? "" : "Changes in the app or by hand"))
            next += 1
        }
        versions.append(try write(next, after, who: who, what: what, counter: counter))
        for v in versions.dropLast(History.limit) { try? FileManager.default.removeItem(at: v.url) }
    }

    private func write(_ n: Int, _ data: Data, who: String, what: String, counter: Int? = nil) throws -> Version {
        let head = Head(what: String(what.prefix(300)), who: String(who.prefix(60)), at: Date(), hash: History.hash(data), counter: counter), url = folder.appendingPathComponent(String(n))
        var d = try JSONEncoder().encode(head)
        d.append(10)
        d.append(try (data as NSData).compressed(using: .lzfse) as Data)
        try Files.write(d, to: url)
        return Version(url: url, number: n, head: head)
    }
}
