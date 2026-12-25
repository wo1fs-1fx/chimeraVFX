import Accelerate
import CryptoKit
import EditCore
import Foundation

/// The decoded sound of media files, kept in the caches folder so that every file is decoded only once.
public final class SoundStore: @unchecked Sendable {
    public static let shared = SoundStore { Places.caches.appendingPathComponent("Sound", isDirectory: true) }

    private let folder: () -> URL
    /// Bytes on disk that are kept. The files used longest ago go first.
    private let limit: Int
    private let lock = NSLock()
    private var open: [String: (sound: DecodedSound, used: Date)] = [:]
    /// Parts someone waits for, and the rest of the files.
    fileprivate let near = OperationQueue(), rest = OperationQueue()
    private let cleaner = DispatchQueue(label: "chimeraedit.sound.cleaner", qos: .utility)
    private var cleaned = Date.distantPast
    /// What nobody has opened for a week goes, too: it takes 5 seconds to decode an hour again.
    private static let age = 7 * 86400.0

    init(limit: Int = 4 << 30, folder: @escaping () -> URL) {
        self.limit = limit
        self.folder = folder
        near.maxConcurrentOperationCount = 6
        near.qualityOfService = .userInitiated
        rest.maxConcurrentOperationCount = 3
        rest.qualityOfService = .default
    }

    /// The sound of a media item. Comes back at once: decoding goes on in the background, and reading waits for what isn't there yet.
    public func sound(_ item: MediaItem, project: ID) throws -> DecodedSound {
        guard let url = Places.file(item, project: project) else { throw CommandError("“\(item.name)” is missing (\(item.path)). Put the file back or relink it.") }
        return try sound(url)
    }

    /// A name for a file as it is now. When the file was changed it is another sound.
    static func key(_ url: URL) throws -> String {
        var s = stat()
        guard stat(url.path, &s) == 0 else { throw CommandError("“\(url.lastPathComponent)” is missing (\(url.path)). Put the file back or relink it.") }
        let mark = "\(url.path)|\(s.st_size)|\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)|\(DecodedSound.version)"
        return SHA256.hash(data: Data(mark.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public func sound(_ url: URL) throws -> DecodedSound {
        let key = try SoundStore.key(url)
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if let o = open[key] { open[key]?.used = now; return o.sound }
        // Sounds nobody needs any more close, so that their files can be removed.
        for (k, o) in open where now.timeIntervalSince(o.used) > 60 || open.count > 200 { open[k] = nil }
        let new = DecodedSound(url, key: key, place: folder().appendingPathComponent(key + ".pcm"), store: self)
        open[key] = (new, now)
        return new
    }

    /// Removes the oldest files until the rest fits, and those nobody has used for long. Files in use stay. Waits for it: the command line tool
    /// is gone long before something in the background gets its turn. (Looking at a hundred files takes a millisecond.)
    public func clean(now: Bool = false) {
        cleaner.sync { [self] in
            guard now || Date().timeIntervalSince(cleaned) > 60 else { return }
            cleaned = Date()
            SoundStore.prune(folder(), to: limit, age: SoundStore.age, SampleFile.isFree)
        }
    }

    /// How much may stay: less than the limit when the disk is nearly full, at most an eighth of what would be free without these files. (An hour takes 1.3 GB.
    /// With less than that it would be decoded, and written, again and again.)
    static func room(_ limit: Int, free: Int, used: Int) -> Int { min(limit, (max(0, free) + used) / 8) }
    static func room(_ limit: Int, in folder: URL, used: Int) -> Int {
        var disk = statfs()
        return statfs(folder.path, &disk) == 0 ? room(limit, free: Int(disk.f_bavail) * Int(disk.f_bsize), used: used) : limit
    }

    /// Removes the oldest files of a folder until it has no more than so many bytes, and all that are older than so many seconds.
    static func prune(_ folder: URL, to limit: Int, age: Double = .infinity, _ isFree: (URL) -> Bool) {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        var list = files.compactMap { u -> (url: URL, size: Int, date: Date)? in
            guard let v = try? u.resourceValues(forKeys: keys) else { return nil }
            return (u, v.totalFileAllocatedSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
        list.sort { $0.date < $1.date }
        var total = list.reduce(0) { $0 + $1.size }
        let most = room(limit, in: folder, used: total)
        for f in list where (total > most || -f.date.timeIntervalSinceNow > age) && isFree(f.url) {
            try? FileManager.default.removeItem(at: f.url)
            total -= f.size
        }
    }

    /// For tests: returns when the cleaning asked for before is done.
    func waitForCleaning() { cleaner.sync {} }
}

/// The sound of one file as 48 kHz stereo.
///
/// It is decoded in chunks, in the background and with several files at a time. What someone asks for comes first, then the
/// rest of the file. The samples go to a file that is mapped into memory, so whatever is there can be read at any position at once.
public final class DecodedSound: SampleSource, @unchecked Sendable {
    /// Counts up when the same file would be decoded differently.
    static let version = 3
    /// Samples in a chunk: 2.7 seconds.
    static let chunk = 1 << 17
    /// (`one`: it is there, and the same on both sides. Then it is written once.)
    private static let missing: UInt8 = 0, there: UInt8 = 1, lost: UInt8 = 2, one: UInt8 = 3

    public let url: URL
    /// The same for the same content.
    public let key: String
    private let place: URL
    private let near: OperationQueue, rest: OperationQueue
    private weak var store: SoundStore?

    private let gate = NSCondition()
    // Guarded by the gate:
    private var file: SampleFile?
    private var problem: String?
    private var state: [UInt8] = []
    private var left = 0
    private var wanted: [Int] = []
    /// Somebody plays it: then the rest is decoded, too.
    private var goesOn = false
    /// The chunk that was read last, and how many were read one after the other.
    private var heard = -9, row = 0
    private enum Work { case none, queued(Int, urgent: Bool), running }
    private var work = Work.none
    private var tickets = 0
    // Used by the decoding thread only (there is one at a time):
    private var unpacker: Unpacker?
    /// macOS' reader has given up in this file.
    private var isHard = false
    private var unsaved = 0
    private var failures = 0

    fileprivate init(_ url: URL, key: String, place: URL, store: SoundStore) {
        self.url = url; self.key = key; self.place = place; self.store = store
        near = store.near; rest = store.rest
        if let f = SampleFile.open(place) { use(f) }
    }

    /// Decodes all of it in the background, for those who can't wait. Exports and checks can: ten seconds out of a recording of two hours cost them
    /// 4 MB, and not 2.7 GB.
    func goOn() {
        gate.lock(); defer { gate.unlock() }
        guard !goesOn else { return }
        goesOn = true
        if file == nil || left > 0 { start(urgent: false) }
    }

    /// Its length in samples. Waits until it is known.
    public func length() throws -> Int {
        gate.lock(); defer { gate.unlock() }
        while file == nil && problem == nil { start(urgent: true); gate.wait() }
        if let problem { throw CommandError(problem) }
        return file?.frames ?? 0
    }

    /// Why there is no sound, or nil (also while that isn't known yet).
    public var failure: String? { gate.lock(); defer { gate.unlock() }; return problem }
    /// Everything has been decoded.
    public var isComplete: Bool { gate.lock(); defer { gate.unlock() }; return file != nil && left == 0 }

    /// Samples from a position on (48,000 a second). Waits for what isn't decoded yet; silent outside of the sound.
    public func samples(from: Int, count: Int) -> (left: [Float], right: [Float]) {
        let s = Stereo(count)
        read(from, count, s.l, s.r, wait: true)
        return (Array(UnsafeBufferPointer(start: s.l, count: count)), Array(UnsafeBufferPointer(start: s.r, count: count)))
    }

    @discardableResult func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        guard count > 0 else { return true }
        gate.lock()
        while file == nil && problem == nil {
            start(urgent: true)
            guard wait else { gate.unlock(); l.clear(count); r.clear(count); return false }
            gate.wait()
        }
        let a = max(0, from), b = min(file?.frames ?? 0, from + count)
        guard let file, a < b else { gate.unlock(); l.clear(count); r.clear(count); return true }
        var holes: [Int] = []
        if left > 0 {
            let first = a / DecodedSound.chunk, final = (b - 1) / DecodedSound.chunk
            for c in first...final {
                while state[c] == DecodedSound.missing {
                    want(c)
                    if wait { gate.wait() } else { holes.append(c); break }
                }
            }
            if final != heard { row = final == heard + 1 ? row + 1 : 0; heard = final }
            // Going on (in either direction) will need the neighbours soon. Who has gone on for a while gets several at a time: so the decoder works side
            // by side with an export, which doesn't have to wait for it.
            let few = row > 4 && (final + 1...final + 3).contains { state.indices.contains($0) && state[$0] == DecodedSound.missing }
            for c in few ? Array(final + 1...final + 6) : [final + 1, first - 1] where state.indices.contains(c) && state[c] == DecodedSound.missing { want(c) }
        }
        let flags = state
        gate.unlock()
        l.clear(a - from); r.clear(a - from)
        (l + (a - from)).copy(file.left + a, b - a)
        for c in a / DecodedSound.chunk...(b - 1) / DecodedSound.chunk {
            let x = max(a, c * DecodedSound.chunk), y = min(b, (c + 1) * DecodedSound.chunk)
            (r + (x - from)).copy((flags[c] == DecodedSound.one ? file.left : file.right) + x, y - x)
        }
        l.advanced(by: b - from).clear(from + count - b)
        r.advanced(by: b - from).clear(from + count - b)
        // These may be half written just now.
        for c in holes {
            let x = max(a, c * DecodedSound.chunk), y = min(b, (c + 1) * DecodedSound.chunk)
            (l + (x - from)).clear(y - x)
            (r + (x - from)).clear(y - x)
        }
        return holes.isEmpty
    }

    /// Goes through all of it once, from start to end, and keeps nothing of what has to be decoded for that: to know how loud an hour of sound is takes no
    /// gigabyte on the disk. `use` gets a chunk and how many samples of it count.
    func pass(_ use: (Stereo, Int) -> Void) throws {
        let frames = try length()
        gate.lock()
        let file = file, flags = state
        gate.unlock()
        var unpacker: Unpacker?, failures = 0
        for c in flags.indices {
            let start = c * DecodedSound.chunk, n = min(DecodedSound.chunk, frames - start)
            autoreleasepool {
                var part: Stereo?
                if let file, [DecodedSound.there, DecodedSound.one].contains(flags[c]) {
                    let s = Stereo(DecodedSound.chunk)
                    s.l.copy(file.left + start, n)
                    s.r.copy((flags[c] == DecodedSound.one ? file.left : file.right) + start, n)
                    part = s
                } else if flags[c] == DecodedSound.missing, failures < 30 {
                    do {
                        let u = try unpacker ?? Unpacker(url)
                        unpacker = u
                        let s = try u.read(c)
                        DecodedSound.soften(s, start, of: frames)
                        part = s
                        failures = 0
                    } catch { failures += 1 }
                }
                use(part ?? Stereo(DecodedSound.chunk), n)
            }
        }
    }

    // MARK: Decoding

    private func use(_ f: SampleFile) {
        file = f
        state = f.flags
        left = state.reduce(0) { $0 + ($1 == DecodedSound.missing ? 1 : 0) }
    }

    /// Puts a chunk in line. (Gate held.)
    private func want(_ c: Int) {
        if !wanted.contains(c) { wanted.append(c) }
        start(urgent: true)
    }

    /// Makes sure that someone works on it. (Gate held.)
    private func start(urgent: Bool) {
        switch work {
        case .running: return // it looks at what is wanted after every chunk
        case .queued(_, let was) where was || !urgent: return
        default: break
        }
        tickets += 1
        let ticket = tickets
        work = .queued(ticket, urgent: urgent)
        (urgent ? near : rest).addOperation { [self] in run(ticket, urgent) }
    }

    private func run(_ ticket: Int, _ urgent: Bool) {
        gate.lock()
        guard case .queued(ticket, _) = work else { gate.unlock(); return }
        work = .running
        let isNew = file == nil && problem == nil
        gate.unlock()
        if isNew { prepare() }
        while let c = next(urgent) { autoreleasepool { decode(c) } }
    }

    /// Finds out how long the sound is and makes a place for it.
    private func prepare() {
        var found: SampleFile?, trouble: String?
        do {
            let u = try Unpacker(url)
            unpacker = u
            store?.clean()
            found = try SampleFile.make(place, frames: u.frames)
        } catch { trouble = "\(error)" }
        gate.lock()
        if let found { use(found) } else { problem = trouble ?? "The sound can't be read." }
        gate.broadcast()
        gate.unlock()
    }

    /// The chunk to go on with, or nil when this run is over. What someone waits for comes first and is done in the fast lane.
    private func next(_ urgent: Bool) -> Int? {
        gate.lock()
        wanted.removeAll { state[$0] != DecodedSound.missing }
        // Before a pause: what is there is of use to the next program only when it is noted.
        if unsaved > 0, left > 0, wanted.isEmpty, !goesOn, let f = file {
            let flags = state
            gate.unlock()
            f.save(flags)
            unsaved = 0
            return next(urgent)
        }
        let at = unpacker?.at ?? 0, near = wanted.first { (at...at + 2).contains($0) }
        if left > 0, urgent == !wanted.isEmpty {
            defer { gate.unlock() }
            // Going on costs nothing, starting elsewhere does. (Behind a damaged place no reader is open. Beginning before it again would end at it again, for ever.)
            if let w = wanted.first { return near == nil || unpacker?.at == nil ? w : at }
            return state.indices.contains(at) && state[at] == DecodedSound.missing ? at : state[min(at, state.count)...].firstIndex(of: DecodedSound.missing) ?? state.firstIndex(of: DecodedSound.missing)
        }
        let f = file, flags = state, isDone = left == 0
        work = .none
        if !isDone { if goesOn || !wanted.isEmpty { start(urgent: !wanted.isEmpty) } else { closeLater(tickets) } }
        gate.unlock()
        if isDone, let f {
            unpacker = nil
            if unsaved > 0 { f.save(flags); unsaved = 0; store?.clean() }
        }
        return nil
    }

    /// Open readers take some megabytes for each file. They go when nobody has wanted anything more for a few seconds.
    private func closeLater(_ ticket: Int) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            gate.lock()
            guard case .none = work, tickets == ticket else { return gate.unlock() }
            let old = unpacker
            unpacker = nil
            gate.unlock()
            // (It takes a moment to close them, and nobody has to wait for that.)
            withExtendedLifetime(old) {}
        }
    }

    private func decode(_ c: Int) {
        gate.lock(); let f = file, isMissing = state[c] == DecodedSound.missing; gate.unlock()
        // (Another program may have done it since this one opened the file. One that isn't missing is on the way to another: the reader has to get past it.)
        if isMissing, let done = f?.note(of: c) { return mark(c, done) }
        do {
            let u = try unpacker ?? Unpacker(url, isHard: isHard)
            unpacker = u
            defer { isHard = u.isHard }
            try finish(c, try u.read(c))
            failures = 0
        } catch {
            // A damaged place stays silent. What can't be read at all isn't tried forever.
            failures += 1
            gate.lock()
            for i in failures < 30 ? c..<c + 1 : 0..<state.count where state[i] == DecodedSound.missing { state[i] = DecodedSound.lost; left -= 1 }
            gate.broadcast()
            gate.unlock()
        }
    }

    private func finish(_ c: Int, _ part: Stereo) throws {
        gate.lock()
        let f = file, flags = state
        gate.unlock()
        guard let f, flags[c] == DecodedSound.missing else { return }
        let start = c * DecodedSound.chunk, n = min(DecodedSound.chunk, f.frames - start)
        DecodedSound.soften(part, start, of: f.frames)
        let isOne = memcmp(part.l, part.r, n * 4) == 0
        var full: SampleFile?
        if !f.write(part, at: start, count: n, once: isOne) {
            // The disk is full: go on in memory, with what is there already.
            let m = try SampleFile.make(nil, frames: f.frames)
            for i in flags.indices where flags[i] == DecodedSound.there || flags[i] == DecodedSound.one { m.copy(from: f, at: i * DecodedSound.chunk, count: min(DecodedSound.chunk, f.frames - i * DecodedSound.chunk)) }
            _ = m.write(part, at: start, count: n, once: isOne)
            full = m
        }
        if let full { gate.lock(); file = full; gate.unlock() }
        mark(c, isOne ? DecodedSound.one : DecodedSound.there)
        // (What is only in memory isn't in the file.)
        guard full == nil else { return }
        unsaved += 1
        if unsaved >= 128 { gate.lock(); let now = state; gate.unlock(); f.save(now); unsaved = 0 }
    }

    /// A chunk is there.
    private func mark(_ c: Int, _ what: UInt8) {
        gate.lock(); defer { gate.unlock() }
        if state[c] == DecodedSound.missing { left -= 1 }
        state[c] = what
        gate.broadcast()
    }

    /// Recordings that stop in the middle of a wave would click where they end, and tightly cut ones where they start.
    private static func soften(_ s: Stereo, _ start: Int, of frames: Int) {
        let head = 16, tail = min(144, frames / 2)
        if start == 0 { for i in 0..<min(head, frames) { let g = Float(i + 1) / Float(head + 1); s.l[i] *= g; s.r[i] *= g } }
        for i in stride(from: max(0, frames - tail - start), to: min(s.count, frames - start), by: 1) {
            let g = Float(frames - start - i) / Float(tail + 1)
            s.l[i] *= g; s.r[i] *= g
        }
    }
}

/// Decodes a file chunk by chunk. The readers stay open behind a chunk, as going on costs nothing.
private final class Unpacker {
    private let tracks: SoundTracks
    private var readers: (list: [TrackReader], at: Int)?
    /// macOS' reader has given up in this file.
    private(set) var isHard: Bool

    init(_ url: URL, isHard: Bool = false) throws { tracks = try SoundTracks(url); self.isHard = isHard }

    var frames: Int { tracks.frames }
    /// The chunk that costs nothing more now, if there is one.
    var at: Int? { readers?.at }

    /// A chunk of all tracks together.
    func read(_ c: Int) throws -> Stereo {
        let t = tracks, start = c * DecodedSound.chunk, part = Stereo(DecodedSound.chunk)
        do {
            if readers?.at != c { readers = (try t.tracks.map { try TrackReader($0, of: t.asset, from: start, byPacket: isHard) }, c) }
            for r in readers?.list ?? [] { try r.add(DecodedSound.chunk, to: part) }
            readers?.at = c + 1
        } catch {
            readers = nil
            // macOS reads ahead, and gives up many seconds before the packet it can't take. By packet, only what is damaged gets lost, and that can be nothing.
            if !isHard, t.tracks.contains(where: { $0.packets != nil }) { isHard = true; return try read(c) }
            // In other kinds of files it gets close when it is asked for a third of a second at a time.
            part.clear()
            let n = DecodedSound.chunk / 8
            var lost = 0
            for k in 0..<8 {
                let piece = Stereo(n)
                do { for one in t.tracks { try TrackReader(one, of: t.asset, from: start + k * n, count: n, byPacket: isHard).add(n, to: piece) } } catch { lost += 1; continue }
                (part.l + k * n).copy(piece.l, n)
                (part.r + k * n).copy(piece.r, n)
            }
            if lost == 8 { throw error }
        }
        return part
    }
}

/// The file behind a decoded sound: what is there of each chunk, then all left samples, then all right ones. It is mapped for
/// reading but written with pwrite, so that a full disk is an answer and not a crash.
private final class SampleFile {
    private static let magic: UInt64 = 0x3130_4453_5846_5643 // CVFXSD01
    private static let page = 16_384

    let frames: Int
    /// As they were when the file was opened.
    private(set) var flags: [UInt8]
    let left: UnsafePointer<Float>, right: UnsafePointer<Float>
    private let memory: UnsafeMutableRawPointer
    private let size: Int, head: Int, plane: Int
    private let fd: Int32

    private static func sizes(_ frames: Int) -> (chunks: Int, head: Int, plane: Int) {
        func round(_ n: Int) -> Int { (n + page - 1) / page * page }
        let chunks = (frames + DecodedSound.chunk - 1) / DecodedSound.chunk
        return (chunks, round(32 + chunks), round(frames * 4))
    }

    private init?(_ fd: Int32, frames: Int, flags: [UInt8]) {
        let s = SampleFile.sizes(frames)
        self.frames = frames; self.flags = flags; self.fd = fd
        head = s.head; plane = s.plane; size = s.head + 2 * s.plane
        let m = fd >= 0 ? mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0) : mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let m, m != MAP_FAILED else { return nil }
        memory = m
        left = UnsafePointer((m + head).assumingMemoryBound(to: Float.self))
        right = UnsafePointer((m + head + plane).assumingMemoryBound(to: Float.self))
    }
    deinit { munmap(memory, size); if fd >= 0 { close(fd) } }

    /// Opens one that was made before.
    static func open(_ url: URL) -> SampleFile? {
        let fd = Darwin.open(url.path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var h = [UInt64](repeating: 0, count: 4), s = stat()
        if pread(fd, &h, 32, 0) == 32, h[0] == magic, h[1] > 0, h[1] < 1 << 40, fstat(fd, &s) == 0 {
            let frames = Int(h[1]), z = sizes(frames)
            var flags = [UInt8](repeating: 0, count: z.chunks)
            if Int(s.st_size) == z.head + 2 * z.plane, pread(fd, &flags, z.chunks, 32) == z.chunks {
                // Keeps others from removing it, and says that it is still needed.
                flock(fd, LOCK_SH | LOCK_NB)
                futimes(fd, nil)
                if let f = SampleFile(fd, frames: frames, flags: flags.map { [1, 3].contains($0) ? $0 : 0 }) { return f }
            }
        }
        close(fd)
        return nil
    }

    /// Makes an empty one: in memory when `url` is nil or the disk has no room for it.
    static func make(_ url: URL?, frames: Int) throws -> SampleFile {
        let z = sizes(frames), none = [UInt8](repeating: 0, count: z.chunks)
        if let url {
            let folder = url.deletingLastPathComponent(), size = z.head + 2 * z.plane
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var disk = statfs()
            let room = statfs(folder.path, &disk) == 0 ? Int(disk.f_bavail) * Int(disk.f_bsize) : 0
            let draft = folder.appendingPathComponent(".\(UUID().uuidString)")
            let fd = room > size + 1 << 30 ? Darwin.open(draft.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600) : -1
            if fd >= 0 {
                let h: [UInt64] = [magic, UInt64(frames), 0, 0]
                let isMade = ftruncate(fd, off_t(size)) == 0 && pwrite(fd, h, 32, 0) == 32 && flock(fd, LOCK_SH | LOCK_NB) == 0
                if isMade, renamex_np(draft.path, url.path, UInt32(RENAME_EXCL)) == 0, let f = SampleFile(fd, frames: frames, flags: none) { return f }
                close(fd)
                unlink(draft.path)
                // Another program was faster: use its file too.
                if let f = open(url), f.frames == frames { return f }
            }
        }
        guard let f = SampleFile(-1, frames: frames, flags: none) else { throw CommandError("There is no room to decode the sound. Free some disk space.") }
        return f
    }

    /// Nobody has it open, in this or another program.
    static func isFree(_ url: URL) -> Bool {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) == 0
    }

    /// False when the disk is full. `once`: both sides are the same, and only the left one is written.
    func write(_ s: Stereo, at start: Int, count: Int, once: Bool) -> Bool {
        let bytes = count * 4
        for (from, plane) in [(s.l, head), (s.r, head + plane)].prefix(once ? 1 : 2) {
            if fd < 0 { memcpy(memory + plane + start * 4, from, bytes); continue }
            // Where nothing was written there are zeros already, and they take no room.
            if from.peak(count) == 0 { continue }
            var done = 0
            while done < bytes {
                let n = pwrite(fd, UnsafeRawPointer(from) + done, bytes - done, off_t(plane + start * 4 + done))
                if n <= 0 { if n < 0 && errno == EINTR { continue }; return false }
                done += n
            }
        }
        return true
    }

    /// Takes over a part of another one (in memory only).
    func copy(from o: SampleFile, at start: Int, count: Int) {
        guard fd < 0 else { return }
        memcpy(memory + head + start * 4, o.left + start, count * 4)
        memcpy(memory + head + plane + start * 4, o.right + start, count * 4)
    }

    /// Notes which chunks are there. The samples have to reach the disk before their flags do. Nothing is said about the others: another program may have
    /// decoded and noted them in the meantime.
    func save(_ state: [UInt8]) {
        guard fd >= 0 else { return }
        if fcntl(fd, F_BARRIERFSYNC) == -1 { fsync(fd) }
        var i = 0
        while i < state.count {
            let n = state[i...].prefix { $0 == 1 || $0 == 3 }.count
            if n > 0 { pwrite(fd, Array(state[i..<i + n]), n, off_t(32 + i)) }
            i += n + 1
        }
    }

    /// What is noted of a chunk by now, by whichever program. nil when it isn't there.
    func note(of c: Int) -> UInt8? {
        var n: UInt8 = 0
        return fd >= 0 && pread(fd, &n, 1, off_t(32 + c)) == 1 && (n == 1 || n == 3) ? n : nil
    }
}
