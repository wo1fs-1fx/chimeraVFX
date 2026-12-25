import EditCore
import Foundation
import os
import QuartzCore

/// What a media file turned out to be.
enum Opened {
    case footage(Footage)
    case still(Still)

    func close() {
        switch self {
        case .footage(let f): f.close()
        case .still(let s): s.close()
        }
    }

    var isClosed: Bool {
        switch self {
        case .footage(let f): f.isClosed
        case .still(let s): s.isClosed
        }
    }
}

/// The media files in use. The viewer, exports and thumbnails share them, so that each is opened and decoded once.
final class OpenFiles: @unchecked Sendable {
    static let shared = OpenFiles()
    private let lock = NSLock()
    private var files: [String: OpenFile] = [:]
    /// What each file looked like when it was read last; nil when it wasn't there.
    private let marks = OSAllocatedUnfairLock(initialState: [String: FileMark?]())

    /// - Parameter fresh: look at the disk first, in case it was changed just now.
    func open(_ item: MediaItem, project: ID, fresh: Bool = false) -> Opened? {
        let key = key(item, project)
        lock.lock()
        let f = files[key] ?? OpenFile(key)
        files[key] = f
        lock.unlock()
        if fresh { f.look(item, project, now: true) }
        return f.open(item, project: project)
    }

    /// Looks at the disk for those of these files that are open, in case somebody changed them.
    func look(_ items: [MediaItem], project: ID) {
        for m in items {
            lock.lock()
            let f = files[key(m, project)]
            lock.unlock()
            f?.look(m, project)
        }
    }

    private func key(_ m: MediaItem, _ project: ID) -> String { m.path.hasPrefix("asset:") ? "\(project)/\(m.path)" : m.path }

    /// Closes files that nobody asked for in a while.
    /// - Returns: whether others are still open.
    @discardableResult
    func tidy(_ seconds: Double = 60) -> Bool {
        lock.lock()
        let old = files.filter { $0.value.isIdle(seconds) }
        for k in old.keys { files[k] = nil }
        let others = !files.isEmpty
        lock.unlock()
        for f in old.values { f.close() }
        return others
    }

    /// Another file than last time under the same name is news for everybody who kept pictures of it.
    fileprivate func note(_ key: String, _ mark: FileMark?) {
        guard let old = marks.withLock({ $0.updateValue(mark, forKey: key) }), old != mark else { return }
        Outside.changed()
        DispatchQueue.main.async { NotificationCenter.default.post(name: MediaPool.changed, object: nil) }
    }
}

/// One file: opened when it is needed, and again when it was changed on disk.
private final class OpenFile: @unchecked Sendable {
    private let key: String
    private let lock = NSLock()
    private var opened: Opened?
    private var mark: FileMark?
    /// What it looked like when it was found changed. It is only read again once it stays that way: something may still be writing it.
    private var changed: FileMark?
    private var looked = -100.0, used = 0.0
    private var looking = false

    init(_ key: String) { self.key = key }

    func open(_ item: MediaItem, project: ID) -> Opened? {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        used = now
        guard now - looked > 1 else { return opened }
        looked = now
        if opened == nil { load(Places.file(item, project: project)) } else if !looking {
            // Asking the disk can take long (a network drive, one that sleeps), so not while somebody waits for a picture.
            looking = true
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.look(item, project) }
        }
        return opened
    }

    /// Opens it again when the file isn't the same any more.
    /// - Parameter now: even if it changed only just.
    func look(_ item: MediaItem, _ project: ID, now: Bool = false) {
        let url = Places.file(item, project: project), found = url.flatMap { FileMark($0) }
        lock.lock(); defer { lock.unlock() }
        looking = false
        if found == mark, opened != nil || !now { changed = nil; return }
        if !now, found != nil, found != changed {
            changed = found
            // Nobody may ask for a picture meanwhile.
            looking = true
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.look(item, project) }
            return
        }
        changed = nil
        looked = CACurrentMediaTime()
        let old = opened
        load(url)
        old?.close()
    }

    private func load(_ url: URL?) {
        opened = nil
        mark = url.flatMap { FileMark($0) }
        OpenFiles.shared.note(key, mark)
        guard let url, let mark else { return }
        var h = Hasher()
        h.combine(url.path); h.combine(mark)
        let seed = h.finalize()
        FileMark.wake(url)
        if let i = ImageFile(url) {
            opened = i.isAnimated ? i.footage(seed: seed).map { .footage($0) } : .still(Still(i, seed: seed))
        } else if let v = VideoFile(url) {
            opened = .footage(Footage(v, seed: seed))
        }
    }

    /// (Whoever reads a film from end to end, to find its cuts say, asks for it once and holds on to it.)
    func isIdle(_ seconds: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard CACurrentMediaTime() - used > seconds else { return false }
        guard case .footage(var f)? = opened else { return true }
        opened = nil
        defer { opened = .footage(f) }
        return isKnownUniquelyReferenced(&f)
    }
    func close() { lock.lock(); defer { lock.unlock() }; opened?.close(); opened = nil }
}

/// What tells that a file is still the same one.
public struct FileMark: Hashable, Sendable {
    public let size: Int
    let seconds: Int
    let nanoseconds: Int
    let node: UInt64

    public init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        size = Int(s.st_size); seconds = s.st_mtimespec.tv_sec; nanoseconds = s.st_mtimespec.tv_nsec; node = s.st_ino
    }

    /// Waits until the disk is awake or the server answers. While AVFoundation waits for that itself, it lets nobody in this process open
    /// or read any other video.
    static func wake(_ url: URL) {
        let f = Darwin.open(url.path, O_RDONLY)
        guard f >= 0 else { return }
        var first: UInt8 = 0
        _ = Darwin.read(f, &first, 1)
        Darwin.close(f)
    }
}
