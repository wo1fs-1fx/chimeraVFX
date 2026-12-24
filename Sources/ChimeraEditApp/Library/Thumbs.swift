import AppKit
import CryptoKit
import EditCore
import EditRender
import ImageIO

/// The library's still pictures: drawn in the background, the newest wish first, and kept in memory and on disk.
@MainActor
final class Thumbs {
    /// What a picture shows: an item on a backdrop.
    struct Wish: Sendable, Hashable {
        let item: LibraryItem
        let backdrop: Backdrop
        /// The card's: another one when the effect or look behind it changed. It only means something while the app runs.
        let stamp: Int
        var name: String { "\(item.key)#\(item.preset ?? "")@\(onScene ? "scene" : backdrop.key)" }
        var key: String { "\(name).\(stamp)" }
        /// Titles stand on their own ground, generators cover what is below them, and sound has no picture.
        private var onScene: Bool { switch item { case .title, .generator: return true; case .effect: return item.def?.kind == .audio; default: return false } }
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

    /// Pictures for the cache, drawn when nothing else is to do. The first time an effect is drawn its shader has to be compiled, and that is
    /// what takes so long; from then on it is a matter of milliseconds.
    func stock(_ list: [Wish]) { shop.stock(list) }

    /// Playing comes first: nothing is drawn meanwhile.
    var resting = false { didSet { if resting != oldValue { shop.rest(resting) } } }

    // MARK: -

    /// Works through the wishes, two at a time: most of the wait is for shaders being compiled.
    private final class Shop: @unchecked Sendable {
        private final class Bench: @unchecked Sendable {
            let queue = DispatchQueue(label: "chimeraedit.library.thumbs")
            lazy var painter = CardPainter()
        }
        var done: (String, CGImage) -> Void = { _, _ in }
        private let lock = NSLock()
        private var wishes: [Wish] = [], later: [Wish] = [], resting = false, free = [Bench(), Bench()]
        /// Being drawn right now, and drawn into the cache ahead of time.
        private var underway: Set<String> = [], stocked: Set<String> = []
        /// Ones that can't be drawn aren't tried again.
        private var broken: Set<String> = []
        private let folder = Places.caches.appendingPathComponent("Library", isDirectory: true)

        init() { DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 6) { [weak self] in self?.tidy() } }

        func want(_ list: [Wish]) {
            lock.lock(); defer { lock.unlock() }
            wishes = list.filter { !broken.contains($0.key) && !underway.contains($0.key) }
            start()
        }

        func stock(_ list: [Wish]) {
            lock.lock(); defer { lock.unlock() }
            later = list.filter { !broken.contains($0.key) && !stocked.contains($0.key) }
            start()
        }

        func rest(_ on: Bool) {
            lock.lock(); defer { lock.unlock() }
            resting = on
            start()
        }

        /// Puts the free ones to work. The lock is held.
        private func start() {
            while !free.isEmpty, next(free[free.count - 1]) { free.removeLast() }
        }

        /// Gives one its next picture. What is in view comes first, also among the Mac's other work; what is drawn ahead of time stays out of the way.
        /// The lock is held.
        private func next(_ b: Bench) -> Bool {
            guard !resting, !wishes.isEmpty || !later.isEmpty else { return false }
            let now = !wishes.isEmpty, w = now ? wishes.removeFirst() : later.removeFirst()
            if now { underway.insert(w.key) } else { stocked.insert(w.key) }
            b.queue.async(qos: now ? .userInitiated : .utility, flags: .enforceQoS) {
                let failed = autoreleasepool { self.draw(w, now, b.painter) }
                self.lock.lock(); defer { self.lock.unlock() }
                self.underway.remove(w.key)
                if failed { self.broken.insert(w.key) }
                if !self.next(b) { self.free.append(b) }
            }
            return true
        }

        /// From the cache or new. True when it can't be drawn.
        private func draw(_ w: Wish, _ now: Bool, _ painter: CardPainter) -> Bool {
            let file = folder.appendingPathComponent(Shop.file(w) + ".jpg")
            if !now, FileManager.default.fileExists(atPath: file.path) { return false }
            if let i = Shop.read(file) { if now { done(w.key, i) }; return false }
            do {
                let i = try painter.still(w.item, on: w.backdrop)
                if now { done(w.key, i) }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? RenderEngine.write(i, to: file, quality: 0.88)
                return false
            } catch {
                #if DEBUG
                print("library: no picture for \(w.key): \(error)")
                #endif
                return true
            }
        }

        /// The build, what is shown, and on which picture. A changed effect gets a new name, and so do all after an update of the app.
        private static func file(_ w: Wish) -> String {
            var text = "\(build)|\(w.name)|\(CardPainter.width)"
            if let d = w.item.def { text += "|\(d.shader)|\(d.params.map { "\($0.id)=\($0.def.json)" })|\(d.presets.map { $0.values.map { "\($0)=\($1.json)" }.sorted() })" }
            if case .look(let id) = w.item { text += "|\(LookStore.shared.find(id)?.json ?? "")" }
            if case .stack(let id) = w.item { for e in PresetRegistry.shared.stacks.first(where: { $0.id == id })?.effects ?? [] { text += "|\(e.type)\(e.params.map { "\($0)=\($1.json)" }.sorted())" } }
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
