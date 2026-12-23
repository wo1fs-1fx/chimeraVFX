import Foundation
import os
import VFXCore

/// The folder an export works in, next to the place where its file will be: “Trip.mp4.4711-a3f0.unfinished”. The name says for which file it
/// is and which program works in it, so what one leaves behind that was killed in the middle is known, and cleared away the next time.
struct Workshop {
    let url: URL
    private static let ending = ".unfinished"
    /// Those of this program, with the program that works in one for it. Once it quits there are no new ones.
    private struct Mine { var open: [URL: Process?] = [:], quits = false }
    private static let mine = OSAllocatedUnfairLock(uncheckedState: Mine())

    /// Makes one for a file.
    init(for file: URL) throws {
        let mark = "\(getpid())-\(String(UInt32.random(in: 0x1000...0xFFFF), radix: 16))"
        url = file.deletingLastPathComponent().appendingPathComponent("\(Workshop.short(file.lastPathComponent)).\(mark)\(Workshop.ending)", isDirectory: true)
        try Workshop.mine.withLockUnchecked { [url] m in
            guard !m.quits else { throw Exporter.stopped }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            m.open[url] = .some(nil)
        }
    }
    /// Starts a program that works in here. When this one quits, that one ends too: also when that happens at this very moment.
    func start(_ p: Process) throws {
        try Workshop.mine.withLockUnchecked { [url] m in
            guard !m.quits else { throw Exporter.stopped }
            try p.run()
            m.open[url] = p
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
        Workshop.mine.withLock { [url] in $0.open[url] = nil }
    }

    /// A finished file that nobody knows yet: until somebody does, it goes away with the rest.
    static func note(_ u: URL, isLoose: Bool) { mine.withLock { $0.open[u] = isLoose ? .some(nil) : nil } }

    /// Clears away everything of this program, before it quits.
    static func removeAll() {
        let all = mine.withLockUnchecked { m -> [URL: Process?] in m.quits = true; return m.open }
        for (u, p) in all {
            // Not asked to finish: that can take seconds, for a file that is thrown away.
            if let p, p.isRunning { kill(p.processIdentifier, SIGKILL) }
            // (Whoever works in it may make a file at this very moment.)
            for _ in 0..<20 where FileManager.default.fileExists(atPath: u.path) { if (try? FileManager.default.removeItem(at: u)) == nil { usleep(5000) } }
        }
    }

    /// A name can have 255 bytes, and the rest needs room too.
    private static func short(_ name: String) -> String { var n = name; while n.utf8.count > 210 { n.removeLast() }; return n }

    /// The files that are being made in a folder right now, also by other programs, by the names `name` gives them.
    static func making(in folder: URL) -> Set<String> { Set(all(in: folder).filter(\.isAlive).map(\.file)) }
    /// (The disk doesn't tell large letters from small ones.)
    static func name(_ file: URL) -> String { short(file.lastPathComponent).lowercased() }

    /// Clears away what exports left here that were cut off: the program crashed or was killed, or the Mac lost its power.
    static func sweep(_ folder: URL) {
        // In a shared folder another Mac may be at work, whose programs can't be seen from here.
        guard (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? false else { return }
        for w in all(in: folder) where !w.isAlive { try? FileManager.default.removeItem(at: w.url) }
    }

    private static func all(in folder: URL) -> [(url: URL, file: String, isAlive: Bool)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { n in
            guard n.hasSuffix(ending) else { return nil }
            let parts = n.dropLast(ending.count).split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count > 1, let id = parts.last?.split(separator: "-").first.flatMap({ pid_t($0) }) else { return nil }
            return (folder.appendingPathComponent(n, isDirectory: true), parts.dropLast().joined(separator: ".").lowercased(), kill(id, 0) == 0 || errno != ESRCH)
        }
    }
}

extension Exporter {
    /// Names of exports that wait for their turn or are being made: nothing is there yet.
    private static let promised = OSAllocatedUnfairLock(initialState: [String: Int]())
    /// The same however the way there is written, and also before its folder is made: that is looked up as far as it is there.
    private static func key(_ u: URL) -> String {
        var folder = u.standardizedFileURL.deletingLastPathComponent(), rest = u.lastPathComponent
        while folder.path.count > 1 {
            if let p = realpath(folder.path, nil) { defer { free(p) }; return "\(String(cString: p))/\(rest)".lowercased() }
            rest = "\(folder.lastPathComponent)/\(rest)"
            folder.deleteLastPathComponent()
        }
        return "/\(rest)".lowercased()
    }

    /// Keeps a name for an export that is going to be made, so that no other takes it. `release` gives it back.
    public static func promise(_ u: URL) { let k = key(u); promised.withLock { $0[k, default: 0] += 1 } }
    public static func release(_ u: URL) { giveBack(key(u)) }
    private static func giveBack(_ k: String) { promised.withLock { l in let n = l[k] ?? 0; l[k] = n > 1 ? n - 1 : nil } }

    /// A name that is kept for a file to come for as long as somebody holds this: until it is written, or whatever was to write it was given up.
    public final class Promise: Sendable {
        public let url: URL
        private let key: String
        fileprivate init(_ url: URL, _ key: String) { self.url = url; self.key = key }
        deinit { Exporter.giveBack(key) }
    }

    /// Finds the next free name and keeps it, in one go: two that look for one at the same moment get two.
    /// - Parameter itself: it is to be this very place, also when another file is on its way there.
    public static func keep(_ url: URL, itself: Bool = false, mine: (URL) -> Bool = { _ in false }) -> Promise {
        while true {
            let u = itself ? url : freeName(url, mine: mine), k = key(u)
            if promised.withLock({ l in if !itself, l[k] != nil { return false }; l[k, default: 0] += 1; return true }) { return Promise(u, k) }
        }
    }

    /// The same place, or the next free name when something is there or is going to be: “Trip.mp4”, “Trip 2.mp4”, “Trip 3.mp4”. A name that is
    /// `mine` is as good as free.
    public static func freeName(_ url: URL, mine: (URL) -> Bool = { _ in false }) -> URL {
        let folder = url.deletingLastPathComponent(), ending = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)", base = String(url.lastPathComponent.dropLast(ending.count))
        let coming = promised.withLock { $0 }, making = Workshop.making(in: folder)
        var u = url, n = 2
        while FileManager.default.fileExists(atPath: u.path) && !mine(u) || coming[key(u)] != nil || making.contains(Workshop.name(u)) { u = folder.appendingPathComponent("\(base) \(n)\(ending)"); n += 1 }
        return u
    }

    /// Writes a single picture and says where it is. One that was written here and is as it was then is replaced: who looks at a moment again and
    /// again wants only the newest. Anything else that is there stays, and so does one that has to be kept (`keep`).
    public static func picture(_ url: URL, keep: (URL) -> Bool, _ write: (URL) throws -> Void) throws -> URL {
        let u = freeName(url) { seal(of: $0) == seal(for: $0) && !keep($0) }
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(u)
        if let s = seal(for: u) { setxattr(u.path, mark, s, s.utf8.count, 0, 0) }
        return u
    }
    private static let mark = "engineering.chimera.vfx.picture"
    private static func seal(for u: URL) -> String? { FileMark(u).map { "\($0.size) \($0.seconds) \($0.nanoseconds)" } }
    private static func seal(of u: URL) -> String {
        var b = [UInt8](repeating: 0, count: 80)
        return String(decoding: b[..<max(0, getxattr(u.path, mark, &b, b.count, 0, 0))], as: UTF8.self)
    }

    /// Before the program quits: takes away what unfinished exports have written so far.
    public static func clearAway() { Workshop.removeAll() }

    /// A file that was made for a project and isn't in it yet goes away, too. `isLoose` ends when it is about to get in.
    public static func note(_ copy: URL, isLoose: Bool) { Workshop.note(copy, isLoose: isLoose) }
}

/// What is gone once something is written to a place: the file that is there now, or the frames of an earlier export. (Any other folder keeps what it has.)
/// Files are compared and not their names: the disk doesn't tell large letters from small ones, and links lead to the same file.
public struct Replaced {
    private let files: [(url: URL, mark: FileMark)]

    public init(_ url: URL) {
        let all = !ExportTarget.isFolder(url) ? [url] : ExportTarget.holdsOnlyFrames(url) ? (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] : []
        files = all.compactMap { u in FileMark(u).map { (u, $0) } }
    }
    public var isEmpty: Bool { files.isEmpty }

    /// Whether a file of a project is among them: one that it uses where it lies, or one that it was given and has a copy of.
    public func contains(_ m: MediaItem, of project: ID) -> Bool {
        guard let own = Places.file(m, project: project), let mark = FileMark(own) else { return false }
        if files.contains(where: { $0.mark == mark }) { return true }
        guard m.path.hasPrefix("asset:") else { return false }
        let from = Places.origins(of: own).compactMap { FileMark(URL(fileURLWithPath: $0)) }
        return files.contains { from.contains($0.mark) || $0.mark.size == mark.size && FileManager.default.contentsEqual(atPath: $0.url.path, andPath: own.path) }
    }
}
