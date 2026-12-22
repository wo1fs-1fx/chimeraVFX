import AppKit
import CryptoKit
import ImageIO
import VFXCore
import VFXRender

/// The library's still pictures: drawn in the background, the newest wish first, and kept in memory and on disk.
@MainActor
final class Thumbs {
    /// What a picture shows: an item on a backdrop.
    struct Wish: Sendable, Hashable {
        let item: LibraryItem
        let backdrop: Backdrop
        var key: String { "\(item.key)#\(item.preset ?? "")@\(onScene ? "scene" : backdrop.key)" }
        /// Titles stand on their own ground, and generators cover what is below them.
        private var onScene: Bool { switch item { case .title, .generator: return true; default: return false } }
        static func == (a: Wish, b: Wish) -> Bool { a.key == b.key }
        func hash(into h: inout Hasher) { h.combine(key) }
    }

    /// Called when a picture is ready.
    var arrived: (String, CGImage) -> Void = { _, _ in }
    private let shop = Shop()
    private var kept: [String: (picture: CGImage, used: Int)] = [:]
    private var clock = 0

    init() {
        shop.done = { [weak self] key, picture in DispatchQueue.main.async { MainActor.assumeIsolated { self?.keep(key, picture); self?.arrived(key, picture) } } }
    }

    /// The picture, if it is at hand.
    func picture(_ w: Wish) -> CGImage? {
        clock += 1
        guard var k = kept[w.key] else { return nil }
        k.used = clock
        kept[w.key] = k
        return k.picture
    }

    private func keep(_ key: String, _ picture: CGImage) {
        clock += 1
        kept[key] = (picture, clock)
        // About 80 MB.
        if kept.count > 300 { for (k, _) in kept.sorted(by: { $0.value.used < $1.value.used }).prefix(60) { kept[k] = nil } }
    }

    /// Asks for pictures: these and no others. The first one is drawn first.
    func want(_ list: [Wish]) { shop.want(list.filter { kept[$0.key] == nil }) }

    /// Playing comes first: nothing is drawn meanwhile.
    var resting = false { didSet { if resting != oldValue { shop.rest(resting) } } }

    // MARK: -

    /// Works through the wishes on a queue of its own.
    private final class Shop: @unchecked Sendable {
        var done: (String, CGImage) -> Void = { _, _ in }
        private let lock = NSLock()
        private var wishes: [Wish] = [], working = false, resting = false
        /// Ones that can't be drawn aren't tried again.
        private var broken: Set<String> = []
        private let queue = DispatchQueue(label: "vfx.library.thumbs", qos: .utility)
        private lazy var painter = CardPainter()
        private let folder = Places.caches.appendingPathComponent("Library", isDirectory: true)

        init() { queue.asyncAfter(deadline: .now() + 6) { [self] in tidy() } }

        func want(_ list: [Wish]) {
            lock.lock()
            wishes = list.filter { !broken.contains($0.key) }
            let start = !working && !resting && !wishes.isEmpty
            if start { working = true }
            lock.unlock()
            if start { queue.async { self.work() } }
        }

        func rest(_ on: Bool) {
            lock.lock()
            resting = on
            let start = !on && !working && !wishes.isEmpty
            if start { working = true }
            lock.unlock()
            if start { queue.async { self.work() } }
        }

        private func next() -> Wish? {
            lock.lock(); defer { lock.unlock() }
            guard !resting, !wishes.isEmpty else { working = false; return nil }
            return wishes.removeFirst()
        }

        private func work() {
            while let w = next() {
                autoreleasepool {
                    let file = folder.appendingPathComponent(Shop.name(w) + ".jpg")
                    if let i = Shop.read(file) { done(w.key, i); return }
                    do {
                        let i = try painter.still(w.item, on: w.backdrop)
                        done(w.key, i)
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        try? RenderEngine.write(i, to: file, quality: 0.88)
                    } catch {
                        lock.lock(); broken.insert(w.key); lock.unlock()
                    }
                }
            }
        }

        /// The build, what is shown, and on which picture. A changed effect gets a new name, and so do all after an update of the app.
        private static func name(_ w: Wish) -> String {
            var text = "\(build)|\(w.key)|\(CardPainter.width)"
            if let d = w.item.def { text += "|\(d.shader)|\(d.params.map { "\($0.id)=\($0.def.json)" })|\(d.presets.map { $0.values.map { "\($0)=\($1.json)" }.sorted() })" }
            if case .look(let id) = w.item { text += "|\(LookStore.shared.find(id)?.json ?? "")" }
            return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        }
        private static let build: String = {
            let d = Bundle.main.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            return String(Int(d?.timeIntervalSince1970 ?? 0))
        }()

        /// Decoded here, so the interface doesn't have to when it shows it.
        private static func read(_ u: URL) -> CGImage? {
            guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }

        /// Pictures that weren't needed for a month go, and the oldest ones when there are too many.
        private func tidy() {
            let fm = FileManager.default, keys: Set<URLResourceKey> = [.contentAccessDateKey, .fileSizeKey]
            var files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).map { u -> (url: URL, used: Date, size: Int) in
                let v = try? u.resourceValues(forKeys: keys)
                return (u, v?.contentAccessDate ?? .distantPast, v?.fileSize ?? 0)
            }
            files.sort { $0.used > $1.used }
            var total = 0
            let old = Date().addingTimeInterval(-30 * 86400)
            for f in files {
                total += f.size
                if f.used < old || total > 60_000_000 { try? fm.removeItem(at: f.url) }
            }
        }
    }
}
