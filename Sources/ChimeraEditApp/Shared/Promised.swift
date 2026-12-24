import AppKit
import UniformTypeIdentifiers

/// Files that another program makes only when they are let go: Photos, Mail, Messages, Safari, the thumbnail of a new screen recording.
@MainActor
struct Promised {
    static let types = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    private let givers: [NSFilePromiseReceiver]
    /// What they are going to be. Their names come with the files.
    let kinds: [UTType]

    init?(_ info: NSDraggingInfo) {
        var list: [NSFilePromiseReceiver] = []
        info.enumerateDraggingItems(options: [], for: nil, classes: [NSFilePromiseReceiver.self], searchOptions: [:]) { i, _, _ in if let r = i.item as? NSFilePromiseReceiver { list.append(r) } }
        self.init(list)
    }
    /// nil when there is nothing among them that could be used.
    init?(_ list: [NSFilePromiseReceiver]) {
        givers = list
        kinds = list.map { $0.fileTypes.lazy.compactMap { UTType($0) }.first ?? .data }
        guard kinds.contains(where: { k in k == .data || k.isDynamic || [.audiovisualContent, .image, .pdf, .folder].contains { k.conforms(to: $0) } }) else { return nil }
    }

    var name: String { kinds.count == 1 ? Promised.word(kinds[0]) : "\(kinds.count) Files" }
    static func word(_ k: UTType) -> String { k.conforms(to: .image) ? "Picture" : k.conforms(to: .audio) ? "Sound" : k.conforms(to: .audiovisualContent) ? "Video" : "File" }

    /// Hands them over when all of them are there, and says why some aren't. They come into the system's folder for temporary things, which
    /// it clears after a few days: a project makes itself a copy that stays.
    func receive(_ done: @escaping @MainActor ([URL], String?) -> Void) {
        let q = OperationQueue(), all = DispatchGroup(), got = Got()
        for (n, g) in givers.enumerated() {
            // One folder for each: two can have the same name.
            let to = FileManager.default.temporaryDirectory.appendingPathComponent("chimeraEDIT/\(UUID().uuidString)", isDirectory: true)
            do { try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true) } catch { got.add(n, .failure(error)); continue }
            all.enter()
            // (Old programs promise several files at once.)
            let last = Countdown(max(1, g.fileTypes.count)) { all.leave() }
            g.receivePromisedFiles(atDestination: to, options: [:], operationQueue: q) { u, e in got.add(n, e.map { .failure($0) } ?? .success(u)); last.step() }
        }
        all.notify(queue: .main) { MainActor.assumeIsolated { done(got.files, got.why) } }
    }

    private final class Got: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [(n: Int, r: Result<URL, Error>)] = []
        func add(_ n: Int, _ r: Result<URL, Error>) { lock.withLock { list.append((n, r)) } }
        var files: [URL] { lock.withLock { list.sorted { $0.n < $1.n }.compactMap { try? $0.r.get() } } }
        /// The first thing that went wrong.
        var why: String? { lock.withLock { list.lazy.compactMap { if case .failure(let e) = $0.r { return e.localizedDescription }; return nil }.first } }
    }

    private final class Countdown: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Int
        private let end: () -> Void
        init(_ n: Int, _ end: @escaping () -> Void) { left = n; self.end = end }
        func step() { if lock.withLock({ left -= 1; return left == 0 }) { end() } }
    }
}
