import CryptoKit
import EditCore
import Foundation
import os

/// What a project was like at some time. `ProjectStore.versions` lists them, `ProjectStore.version` reads one.
public struct Version: Identifiable, Hashable, Sendable {
    /// Goes up with every version of a project.
    public let number: Int
    public let head: Head
    let url: URL
    public var id: Int { number }

    public struct Head: Codable, Hashable, Sendable {
        /// The change that led to it. Empty when nobody told.
        public var what: String
        /// The agent that made it. Empty for people.
        public var who: String
        public var at: Date
        /// The project's name then.
        public var name: String
        /// SHA-256 of the project file.
        var hash: String
        /// The version that a command made this one from: undoing it leads there. nil when it was made in the app or by hand.
        var from: String?
        /// The last number given out for an id.
        var counter: Int?
        public var clips: Int
        public var duration: Double
    }
}

/// The versions of a project: a folder next to its file, with a small compressed file for each. Commands are undone with them, and people and
/// agents go back to them when it is too late for Undo. Where a project is in them is found by comparing its file with them, so nothing can get
/// out of step. The last steps are all there; further back there are fewer and fewer.
struct History {
    static let steps = 31
    let folder: URL
    init(_ folder: URL) { self.folder = folder }

    static func hash(_ d: Data) -> String {
        let hex = Array("0123456789abcdef".utf8)
        return String(decoding: SHA256.hash(data: d).flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self)
    }

    /// What was read of versions already. They never change, so for each of them once is enough.
    private static let known = OSAllocatedUnfairLock<[URL: (stamp: ProjectStore.Stamp, version: Version)]>(initialState: [:])

    /// Oldest first; all of them, or only the newest.
    func list(last most: Int = .max) -> [Version] {
        let numbers = Places.names(in: folder).compactMap { Int($0) }.sorted(), known = History.known.withLock { $0 }
        var all: [URL: (stamp: ProjectStore.Stamp, version: Version)] = [:]
        let list = numbers.suffix(most).compactMap { i -> Version? in
            let u = folder.appendingPathComponent(String(i))
            guard let stamp = ProjectStore.Stamp(u) else { return nil }
            let v = known[u].flatMap { $0.stamp == stamp ? $0.version : nil } ?? head(i, u)
            all[u] = v.map { (stamp, $0) }
            return v
        }
        // (Only of the project somebody works on. Those that weren't asked for this time are read when they are.)
        for i in numbers.dropLast(most) { let u = folder.appendingPathComponent(String(i)); all[u] = known[u] }
        History.known.withLock { [all] in $0 = all }
        return list
    }

    /// The head is one line of JSON at the start; the rest isn't needed to find a version.
    private func head(_ i: Int, _ u: URL) -> Version? {
        guard let f = try? FileHandle(forReadingFrom: u), let d = try? f.read(upToCount: 4096), let end = d.firstIndex(of: 10),
              let h = try? JSONDecoder().decode(Version.Head.self, from: d[..<end]) else { return nil }
        return Version(number: i, head: h, url: u)
    }

    func data(_ v: Version) throws -> Data {
        guard let d = try? Data(contentsOf: v.url), let end = d.firstIndex(of: 10), let x = try? (Data(d[(end + 1)...]) as NSData).decompressed(using: .lzfse) as Data, History.hash(x) == v.head.hash else {
            throw CommandError("This version is damaged and can't be brought back.")
        }
        return x
    }

    /// Notes the change of a command after `versions`. What was undone before it can still be gone back to, but Redo no longer leads there.
    func add(to versions: [Version], before: (data: Data, project: Project, at: Date), after: (data: Data, project: Project), who: String, what: String) throws {
        var all = versions
        let from = History.hash(before.data)
        if !all.contains(where: { $0.head.hash == from }) { try write(&all, before.data, before.project, who: "", what: "", at: before.at) }
        try write(&all, after.data, after.project, who: who, what: what, at: Date(), from: from)
        thin(all)
    }

    /// Keeps a version, unless it is there already.
    func keep(_ data: Data, _ p: Project, who: String, what: String, at: Date) throws {
        var all = list()
        let hash = History.hash(data)
        guard !all.contains(where: { $0.head.hash == hash }) else { return }
        try write(&all, data, p, who: who, what: what, at: at)
        thin(all)
    }

    private func write(_ all: inout [Version], _ data: Data, _ p: Project, who: String, what: String, at: Date, from: String? = nil) throws {
        let c = p.mainComp, n = (all.last?.number ?? 0) + 1, url = folder.appendingPathComponent(String(n))
        let head = Version.Head(what: String(what.prefix(300)), who: String(who.prefix(60)), at: at, name: String(p.name.prefix(200)), hash: History.hash(data), from: from, counter: p.counter, clips: c.clips.count, duration: c.duration)
        var d = try JSONEncoder().encode(head)
        d.append(10)
        d.append(try (data as NSData).compressed(using: .lzfse) as Data)
        try Files.write(d, to: url)
        all.append(Version(number: n, head: head, url: url))
    }

    /// Of what is older than the last steps, only the newest stays of every ten minutes, later of every hour, then of every day and every month.
    /// People and each agent count for themselves: how something was before an agent came is what one looks for most.
    private func thin(_ all: [Version]) {
        Files.sweep(folder)
        // What the last change came from stays, and what that came from: Undo leads there, however much was tried out and taken back since.
        var way: Set<String> = [], from = all.last?.head.from
        while let h = from, way.count < History.steps - 1, way.insert(h).inserted { from = all.last { $0.head.hash == h }?.head.from }
        var taken: Set<String> = []
        for v in all.dropLast(History.steps).reversed() where !way.contains(v.head.hash) {
            let age = -v.head.at.timeIntervalSinceNow, hour = 3600.0
            let slot = age < 3 * hour ? hour / 6 : (age < 48 * hour ? hour : (age < 60 * 24 * hour ? 24 * hour : 30 * 24 * hour))
            if !taken.insert("\(slot) \((v.head.at.timeIntervalSince1970 / slot).rounded(.down)) \(v.head.who)").inserted { try? FileManager.default.removeItem(at: v.url) }
        }
    }
}
