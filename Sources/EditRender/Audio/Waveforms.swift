import Accelerate
import EditCore
import Foundation

/// The outline of a sound file.
public struct Waveform: Sendable {
    /// Values per second.
    public static let rate = 200.0
    /// The loudest sample in each step, 0…1.
    public var peaks: [Float]
    /// The average level in each step.
    public var levels: [Float]
    public init(peaks: [Float], levels: [Float]) { self.peaks = peaks; self.levels = levels }
}

/// Outlines of media files, for drawing clips. They are made from the decoded sound and kept: in memory, and as small files in the
/// caches folder (3 MB for an hour), so that they are there at once the next time.
public final class Waveforms: @unchecked Sendable {
    public static let shared = Waveforms(.shared) { Places.caches.appendingPathComponent("Waveforms", isDirectory: true) }

    private struct Entry {
        let wave: Waveform
        /// Says which version of the file it is of; nil when that can't be read.
        let key: String?
        /// When it was last looked whether the file is still the same, and when this was last needed.
        var checked: Double, used: Double
    }
    private static let step = 240, magic: [UInt16] = [0x5643, 0x3157]
    /// Values kept in memory: 100 MB, or 17 hours of sound. Bytes on disk.
    private static let most = 25_000_000, limit = 300 << 20

    private let store: SoundStore, folder: () -> URL
    private let work = OperationQueue()
    private let lock = NSLock()
    private var known: [String: Entry] = [:]
    private var waiting: [String: [@MainActor @Sendable () -> Void]] = [:]
    /// Callbacks of files that are done. Those that get ready at nearly the same time are called together.
    private var ready: [@MainActor @Sendable () -> Void] = []

    init(_ store: SoundStore, folder: @escaping () -> URL) {
        self.store = store; self.folder = folder
        work.maxConcurrentOperationCount = 4
        work.qualityOfService = .userInitiated
    }

    /// What is known already; never waits. It is empty when the file has no sound or can't be read.
    public func cached(_ item: MediaItem, project: ID) -> Waveform? {
        let name = name(item, project), now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let entry = known[name], isOld = entry.map { now - $0.checked > 2 } ?? false
        known[name]?.used = now
        if isOld { known[name]?.checked = now }
        lock.unlock()
        // Now and then it looks whether someone has changed the file, or put a missing one back.
        if let entry, isOld { work.addOperation { [self] in
            guard entry.key != key(item, project) else { return }
            lock.lock()
            known[name] = nil
            lock.unlock()
        } }
        return entry?.wave
    }

    /// The file was changed: it is worked out again when somebody asks for it.
    public func forget(_ item: MediaItem, project: ID) { lock.lock(); known[name(item, project)] = nil; lock.unlock() }

    /// Works it out in the background. `done` runs on the main thread, also when there is nothing to be read. It may be asked for as often as one likes.
    public func request(_ item: MediaItem, project: ID, done: @escaping @MainActor @Sendable () -> Void) {
        let name = name(item, project)
        lock.lock()
        let isNew = waiting[name] == nil
        waiting[name, default: []].append(done)
        lock.unlock()
        guard isNew else { return }
        work.addOperation { [self] in
            if (try? load(item, project: project)) == nil { remember(Waveform(peaks: [], levels: []), key(item, project), name) }
            lock.lock()
            let isFirst = ready.isEmpty
            ready += waiting.removeValue(forKey: name) ?? []
            lock.unlock()
            if isFirst { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [self] in
                lock.lock()
                let list = ready
                ready = []
                lock.unlock()
                MainActor.assumeIsolated { for done in list { done() } }
            } }
        }
    }

    /// The same for a task. It may not `load` it: that waits for decoders, and those need one of the few threads that all tasks share.
    public func made(_ item: MediaItem, project: ID) async -> Waveform? {
        if let w = cached(item, project: project) { return w }
        await withCheckedContinuation { c in request(item, project: project) { c.resume() } }
        return cached(item, project: project)
    }

    /// Works it out now. Not in a task.
    /// - Parameter keeps: the decoded sound, too. For somebody who will play it that saves doing it twice; for an agent it would only fill the disk.
    public func load(_ item: MediaItem, project: ID, keeps: Bool = true) throws -> Waveform {
        guard let url = Places.file(item, project: project) else { throw CommandError("“\(item.name)” is missing (\(item.path)). Put the file back or relink it.") }
        let name = name(item, project), key = try SoundStore.key(url)
        lock.lock()
        let entry = known[name]
        lock.unlock()
        if let entry, entry.key == key, !entry.wave.peaks.isEmpty { return entry.wave }
        let place = folder().appendingPathComponent(key + ".wave"), wave: Waveform
        if let w = Waveforms.read(place) { wave = w } else {
            wave = try Waveforms.make(try store.sound(url), keeps: keeps)
            write(wave, to: place)
        }
        remember(wave, key, name)
        return wave
    }

    private func name(_ item: MediaItem, _ project: ID) -> String { "\(project)|\(item.path)" }
    private func key(_ item: MediaItem, _ project: ID) -> String? { Places.file(item, project: project).flatMap { try? SoundStore.key($0) } }

    private func remember(_ wave: Waveform, _ key: String?, _ name: String) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        known[name] = Entry(wave: wave, key: key, checked: now, used: now)
        var total = known.values.reduce(0) { $0 + $1.wave.peaks.count * 2 }
        guard total > Waveforms.most else { return }
        for (old, e) in known.sorted(by: { $0.value.used < $1.value.used }) where total > Waveforms.most && old != name {
            known[old] = nil
            total -= e.wave.peaks.count * 2
        }
    }

    // MARK: Making them

    static func make(_ sound: DecodedSound, keeps: Bool = true) throws -> Waveform {
        let frames = try sound.length(), step = Waveforms.step, count = (frames + step - 1) / step, most = 512
        var peaks = [Float](repeating: 0, count: count), levels = peaks
        let s = Stereo(most * step), n = vDSP_Length(step)
        func measure(_ first: Int) {
            for i in first..<min(count, first + most) {
                let l = s.l + (i - first) * step, r = s.r + (i - first) * step
                var a: Float = 0, b: Float = 0
                vDSP_measqv(l, 1, &a, n)
                vDSP_measqv(r, 1, &b, n)
                peaks[i] = min(1, max(l.peak(step), r.peak(step)))
                levels[i] = min(1, ((a + b) / 2).squareRoot())
            }
        }
        if keeps {
            for first in stride(from: 0, to: count, by: most) {
                sound.read(first * step, most * step, s.l, s.r, wait: true)
                measure(first)
            }
        } else {
            var first = 0, full = 0
            try sound.pass { part, n in
                var at = 0
                while at < n {
                    let k = min(n - at, s.count - full)
                    (s.l + full).copy(part.l + at, k)
                    (s.r + full).copy(part.r + at, k)
                    at += k; full += k
                    if full == s.count { measure(first); first += most; full = 0 }
                }
            }
            if full > 0 { s.clear(full); measure(first) }
        }
        return Waveform(peaks: peaks, levels: levels)
    }

    // MARK: Files

    private static func read(_ url: URL) -> Waveform? {
        guard let data = try? Data(contentsOf: url), data.count > 4, data.count % 4 == 0 else { return nil }
        let all = data.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }, n = all.count / 2 - 1
        guard Array(all[..<2]) == magic else { return nil }
        var scale: Float = 1 / 65535, floats = [Float](repeating: 0, count: 2 * n)
        vDSP_vfltu16(Array(all[2...]), 1, &floats, 1, vDSP_Length(2 * n))
        vDSP_vsmul(floats, 1, &scale, &floats, 1, vDSP_Length(2 * n))
        return Waveform(peaks: Array(floats[..<n]), levels: Array(floats[n...]))
    }

    private func write(_ w: Waveform, to url: URL) {
        let all = Waveforms.magic + (w.peaks + w.levels).map { UInt16(($0 * 65535).rounded()) }, folder = url.deletingLastPathComponent()
        // Without it, it is just made again next time.
        try? Files.write(all.withUnsafeBytes { Data($0) }, to: url, lasting: false)
        SoundStore.prune(folder, to: Waveforms.limit) { _ in true }
    }
}
