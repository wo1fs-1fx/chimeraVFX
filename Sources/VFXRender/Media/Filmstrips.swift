import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
import VFXCore

/// Small pictures of media files for the timeline and the library, kept in memory and on disk.
///
/// While drawing, take what `cached` has and call `request` for the same place: that does nothing when exactly this picture is there,
/// and otherwise makes it and says when to draw again.
public final class Filmstrips: @unchecked Sendable {
    public static let shared = Filmstrips()

    /// Ask for this time to get one good picture of the whole file instead of a certain moment.
    public static let poster = -1.0

    private struct Picture {
        let image: CGImage
        let bytes: Int
        var used: Int
        /// Somebody has drawn it, or at least could have.
        var wasSeen = false
    }
    /// Where a picture belongs: a place on the time grid (-1: the poster) and a height.
    private struct Spot: Hashable { let time: Int; let height: Int }
    private struct Wish { let key: String; let spot: Spot; let item: MediaItem; let project: ID; var tell: [@MainActor @Sendable () -> Void] }

    /// The pictures of one file.
    private final class Strip {
        var pictures: [Spot: Picture] = [:]
        /// What the file looked like when they were made, and when that was checked.
        var mark: FileMark?
        var checked = -100.0
        /// Nothing came of it: wait a while before trying again.
        var failed = -100.0
        /// Somebody makes pictures of it right now.
        var isBusy = false
    }

    private let folder: URL
    private let memoryLimit: Int
    private let diskLimit: Int
    private let lock = NSLock()
    // All below only with the lock held.
    private var strips: [String: Strip] = [:]
    private var bytes = 0
    private var clock = 0
    /// Newest last: those are made first.
    private var wishes: [Wish] = []
    private var workers = 0
    private var news: [@MainActor @Sendable () -> Void] = []
    private var told = -100.0
    private var willTell = false
    /// Bytes on disk, once somebody has counted.
    private var onDisk: Int?

    /// - Parameter folder: where to keep them. nil means with the app's other caches.
    init(folder: URL? = nil, memoryLimit: Int = 160 << 20, diskLimit: Int = 400 << 20) {
        self.folder = folder ?? Places.caches.appendingPathComponent("Thumbnails", isDirectory: true)
        self.memoryLimit = memoryLimit
        self.diskLimit = diskLimit
    }

    // MARK: Asking

    /// The picture nearest to a time, if one is at hand. Quick enough for drawing.
    public func cached(_ item: MediaItem, project: ID, at t: Double, height: Int) -> CGImage? {
        let spot = place(item, t, height)
        lock.lock(); defer { lock.unlock() }
        guard let strip = strips[key(item, project)] else { return nil }
        clock += 1
        var best = spot
        if strip.pictures[spot] == nil {
            var least = Int.max
            for s in strip.pictures.keys {
                // The right time counts most, then being large enough, then not being larger than necessary.
                let off = spot.time < 0 || s.time < 0 ? (s.time == spot.time ? 0 : 100_000) : abs(s.time - spot.time)
                let cost = off * 10 + (s.height < spot.height ? 5 : 0) + (s.height == spot.height ? 0 : 1)
                if cost < least { least = cost; best = s }
            }
        }
        strip.pictures[best]?.used = clock
        strip.pictures[best]?.wasSeen = true
        return strip.pictures[best]?.image
    }

    /// Makes it in the background. `done` runs on the main thread when there is something new to show.
    ///
    /// The newest requests come first. When hundreds pile up, the oldest are dropped, without calling `done`: ask again when drawing.
    public func request(_ item: MediaItem, project: ID, at t: Double, height: Int, done: @escaping @MainActor @Sendable () -> Void) {
        guard item.kind != .audio else { return }
        let spot = place(item, t, height), key = key(item, project), now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        let strip = strips[key] ?? Strip()
        strips[key] = strip
        if let p = strip.pictures[spot] {
            // It can have come in after the caller looked for it.
            if !p.wasSeen { news.append(done); tell() }
            if now - strip.checked < 5 { return }
        }
        guard now - strip.failed > 10 else { return }
        var wish = Wish(key: key, spot: spot, item: item, project: project, tell: [])
        if let i = wishes.lastIndex(where: { $0.spot == spot && $0.key == key }) { wish = wishes.remove(at: i) }
        // Whoever draws sixty times a second would otherwise be called sixty times.
        if wish.tell.count < 16 { wish.tell.append(done) }
        wishes.append(wish)
        if wishes.count > 300 { wishes.removeFirst(wishes.count - 300) }
        guard workers < 2 else { return }
        workers += 1
        DispatchQueue.global(qos: .utility).async { [self] in while let (strip, batch) = next() { make(batch, strip) } }
    }

    /// One good picture of a file, not a black one from a fade. Can take a moment, so not on the main thread; for drawing, use
    /// `cached` and `request` with the time `Filmstrips.poster`.
    public func poster(_ item: MediaItem, project: ID, height: Int = 360) -> CGImage? {
        guard item.kind != .audio else { return nil }
        let spot = place(item, Filmstrips.poster, height), key = key(item, project)
        lock.lock()
        let strip = strips[key] ?? Strip()
        strips[key] = strip
        let have = strip.pictures[spot]?.image
        lock.unlock()
        if let have { return have }
        make([Wish(key: key, spot: spot, item: item, project: project, tell: [])], strip)
        lock.lock(); defer { lock.unlock() }
        return strip.pictures[spot]?.image
    }

    private func key(_ item: MediaItem, _ project: ID) -> String { item.path.hasPrefix("asset:") ? "\(project)/\(item.path)" : item.path }

    /// Rounds a time and a height, so that zooming finds pictures that are there already.
    private func place(_ item: MediaItem, _ t: Double, _ height: Int) -> Spot {
        let h = [48, 96, 160, 256, 400].first { $0 >= height } ?? 640
        guard item.kind == .video, item.duration > 0 else { return Spot(time: 0, height: h) }
        if t < 0 || t.isNaN { return Spot(time: -1, height: h) }
        let step = Filmstrips.step(item.duration)
        return Spot(time: Int((min(t, item.duration) / step).rounded()), height: h)
    }

    /// Seconds between two pictures.
    private static func step(_ duration: Double) -> Double { duration <= 12 ? 0.25 : duration <= 120 ? 0.5 : duration <= 1200 ? 1 : 2 }

    // MARK: Making them

    /// The newest request, and others of the same file and height: together they take much less time.
    private func next() -> (Strip, [Wish])? {
        lock.lock(); defer { lock.unlock() }
        guard let first = wishes.last(where: { strips[$0.key]?.isBusy == false }), let strip = strips[first.key] else { workers -= 1; return nil }
        var batch: [Wish] = []
        for i in wishes.indices.reversed() where batch.count < 12 && wishes[i].key == first.key && wishes[i].spot.height == first.spot.height {
            batch.append(wishes.remove(at: i))
        }
        strip.isBusy = true
        return (strip, batch)
    }

    private func make(_ batch: [Wish], _ strip: Strip) {
        guard let first = batch.first else { return }
        let url = Places.file(first.item, project: first.project), mark = url.flatMap { FileMark($0) }
        lock.lock()
        if strip.mark != mark {
            for p in strip.pictures.values { bytes -= p.bytes }
            strip.pictures = [:]
            strip.mark = mark
        }
        strip.checked = CACurrentMediaTime()
        // Those that are here already only had to be checked, or came while somebody else asked for them.
        var open = batch.filter { strip.pictures[$0.spot] == nil }
        for w in batch { if let p = strip.pictures[w.spot], !p.wasSeen, !w.tell.isEmpty { news += w.tell; tell() } }
        lock.unlock()

        var made = 0
        if let url, let mark {
            open.removeAll { w in
                guard let image = read(url, mark, w) else { return false }
                keep(image, w, strip)
                made += 1
                return true
            }
            Filmstrips.pictures(url, first.item, open.map(\.spot.time), height: first.spot.height) { time, image in
                for w in open where w.spot.time == time {
                    keep(image, w, strip)
                    write(image, url, mark, w)
                    made += 1
                }
            }
        }
        lock.lock()
        strip.isBusy = false
        if made == 0, !open.isEmpty { strip.failed = CACurrentMediaTime() }
        lock.unlock()
    }

    /// Decodes pictures and hands each over as soon as it is there.
    private static func pictures(_ url: URL, _ item: MediaItem, _ times: [Int], height: Int, _ take: (Int, CGImage) -> Void) {
        guard !times.isEmpty else { return }
        if let file = ImageFile(url) {
            let last = file.delays.count - 1, t = file.isAnimated ? file.table : nil
            for i in times.sorted() {
                let k = i < 0 ? last / 3 : t?.picture(at: Double(i) * step(item.duration)) ?? 0
                if let image = file.thumbnail(k, height: height) { take(i, image) }
            }
            return
        }
        let asset = AVURLAsset(url: url), step = step(item.duration)
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 0, height: height)
        // Any picture close by will do: jumping to the start of a group is much quicker than decoding up to an exact frame.
        let near = CMTime(seconds: step / 2, preferredTimescale: 600)
        g.requestedTimeToleranceBefore = near
        g.requestedTimeToleranceAfter = near
        func ask(_ seconds: [Double], _ take: (Double, CGImage) -> Void) {
            let list = seconds.map { CMTime(seconds: $0, preferredTimescale: 90000) }, results = Inbox()
            g.generateCGImagesAsynchronously(forTimes: list.map { NSValue(time: $0) }) { t, image, _, _, _ in results.put(t.seconds, image) }
            for _ in list { if let (t, image) = results.get(), let image { take(t, image) } }
        }
        // In order: going on is quicker than going back.
        let moments = times.filter { $0 >= 0 }.sorted()
        // The last grid point can lie at the very end, where no picture is any more.
        let end = max(0, item.duration - 0.05)
        if !moments.isEmpty {
            var names: [Int: Int] = [:]
            let seconds = moments.map { i -> Double in let t = min(Double(i) * step, end); names[Int((t * 90000).rounded())] = i; return t }
            ask(seconds) { t, image in if let i = names[Int((t * 90000).rounded())] { take(i, image) } }
        }
        if times.contains(-1) {
            // Several moments, and the one with most to see: films begin black, and cameras in somebody's pocket.
            let d = item.duration
            var best: (score: Double, image: CGImage)?
            for t in [min(1, d * 0.1), min(4, d * 0.25), d * 0.4, d * 0.6] {
                ask([min(t, end)]) { _, image in
                    let s = image.interest
                    if s > best?.score ?? -1 { best = (s, image) }
                }
                if let b = best, b.score > 0.12 { break }
            }
            if let best { take(-1, best.image) }
        }
    }

    /// Passes results from the generator's thread to the one that waits for them.
    private final class Inbox: @unchecked Sendable {
        private let lock = NSCondition()
        private var list: [(Double, CGImage?)] = []
        func put(_ t: Double, _ i: CGImage?) { lock.lock(); list.append((t, i)); lock.signal(); lock.unlock() }
        func get() -> (Double, CGImage?)? {
            lock.lock(); defer { lock.unlock() }
            let limit = Date(timeIntervalSinceNow: 20)
            while list.isEmpty { if !lock.wait(until: limit) { return nil } }
            return list.removeFirst()
        }
    }

    private func keep(_ image: CGImage, _ w: Wish, _ strip: Strip) {
        lock.lock(); defer { lock.unlock() }
        clock += 1
        let size = image.bytesPerRow * image.height
        if let old = strip.pictures[w.spot] { bytes -= old.bytes }
        strip.pictures[w.spot] = Picture(image: image, bytes: size, used: clock)
        bytes += size
        if bytes > memoryLimit { trim() }
        guard !w.tell.isEmpty else { return }
        news += w.tell
        tell()
    }

    /// Forgets the pictures nobody has drawn for longest.
    private func trim() {
        let all = strips.values.flatMap { s in s.pictures.map { (s, $0.key, $0.value) } }.sorted { $0.2.used < $1.2.used }
        for (strip, spot, p) in all {
            guard bytes > memoryLimit * 3 / 4 else { break }
            strip.pictures[spot] = nil
            bytes -= p.bytes
        }
        for (k, s) in strips where s.pictures.isEmpty && !s.isBusy && !wishes.contains(where: { $0.key == k }) { strips[k] = nil }
    }

    /// Calls back on the main thread, at most twenty times a second however many pictures come.
    private func tell() {
        guard !willTell else { return }
        willTell = true
        let wait = max(0, told + 0.05 - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
            lock.lock()
            let list = news
            news = []
            willTell = false
            told = CACurrentMediaTime()
            lock.unlock()
            MainActor.assumeIsolated { for f in list { f() } }
        }
    }

    // MARK: On disk

    private func file(_ url: URL, _ mark: FileMark, _ w: Wish) -> URL {
        let name = "\(url.path)|\(mark.size)|\(mark.seconds).\(mark.nanoseconds)|\(w.spot.time)|\(w.spot.height)|\(Filmstrips.step(w.item.duration))"
        let hash = SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(hash.prefix(2)), isDirectory: true).appendingPathComponent("\(hash).jpg")
    }

    private func read(_ url: URL, _ mark: FileMark, _ w: Wish) -> CGImage? {
        let f = file(url, mark, w)
        guard let data = try? Data(contentsOf: f), let s = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        // The oldest are removed first, so say that it is still wanted. Once a day is enough.
        if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d.timeIntervalSinceNow < -86400 {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path)
        }
        return image
    }

    private func write(_ image: CGImage, _ url: URL, _ mark: FileMark, _ w: Wish) {
        let f = file(url, mark, w), data = NSMutableData()
        // JPEG has no transparency; readers go by the content, not by the name.
        let type = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) ? UTType.jpeg : .png
        guard let d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: f, options: .atomic)) != nil else { return }
        lock.lock()
        let count = onDisk == nil
        onDisk = (onDisk ?? 0) + data.length
        let isFull = onDisk ?? 0 > diskLimit
        lock.unlock()
        if count || isFull { clean() }
    }

    /// Counts what is on disk, and removes the oldest when it is too much.
    private func clean() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        var all: [(url: URL, size: Int, date: Date)] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) {
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
                all.append((u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast))
            }
        }
        var total = all.reduce(0) { $0 + $1.size }
        if total > diskLimit {
            for f in all.sorted(by: { $0.date < $1.date }) {
                guard total > diskLimit * 3 / 4 else { break }
                if (try? FileManager.default.removeItem(at: f.url)) != nil { total -= f.size }
            }
        }
        lock.lock()
        onDisk = total
        lock.unlock()
    }
}

private extension CGImage {
    /// How much there is to see, 0…1: low for black, white and other even pictures.
    var interest: Double {
        let n = 24
        var p = [UInt8](repeating: 0, count: n * n)
        guard let c = CGContext(data: &p, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        c.draw(self, in: CGRect(x: 0, y: 0, width: n, height: n))
        let v = p.map { Double($0) / 255 }, mean = v.reduce(0, +) / Double(v.count)
        let spread = (v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count)).squareRoot()
        return spread * min(1, mean * 5)
    }
}
