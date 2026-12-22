import AppKit
import Foundation
import Observation
import VFXAgent
import VFXCore
import VFXRender

/// Pictures of projects for the start screen: one frame each, drawn in the background and kept with the caches.
@MainActor @Observable
final class Posters {
    private(set) var images: [ID: NSImage] = [:]
    /// The agent that changed a project last. Not there when a person did.
    private(set) var agents: [ID: String] = [:]

    /// What is known about a picture: which version of the project it shows, and who made that version.
    private struct Note: Codable, Sendable { var modified: Date; var agent: String?; var empty: Bool }
    @ObservationIgnored private var notes: [ID: Note] = [:]
    @ObservationIgnored private var asked: [ID: Date] = [:]
    @ObservationIgnored private var painter: Painter?
    @ObservationIgnored private var rest: DispatchWorkItem?
    @ObservationIgnored private var watcher: Watcher?
    @ObservationIgnored private var open: Project?
    @ObservationIgnored private var pause: DispatchWorkItem?

    nonisolated static var folder: URL { Places.caches.appendingPathComponent("Posters", isDirectory: true) }
    nonisolated private static func file(_ id: ID, _ ending: String) -> URL { folder.appendingPathComponent("\(id).\(ending)") }

    /// Keeps the picture of the open project fresh: after a pause in the work, and when it is closed.
    func follow(_ m: AppModel) {
        watcher = Watcher { [weak self, weak m] in
            guard let self, let m else { return }
            _ = m.revision
            let p = m.project
            self.pause?.cancel()
            if let last = self.open, last.id != p?.id { self.paint(last) }
            self.open = p
            guard let p else { return }
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let o = self?.open, o.modified == p.modified, self?.notes[o.id]?.modified != p.modified { self?.paint(o) } } }
            self.pause = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
        }
    }

    func forget(_ id: ID) {
        images[id] = nil; notes[id] = nil; agents[id] = nil; asked[id] = nil
        for e in ["jpg", "json"] { try? FileManager.default.removeItem(at: Posters.file(id, e)) }
    }

    /// The files behind the pictures are gone: they are drawn again when they are wanted.
    func empty() { images = [:]; notes = [:]; asked = [:] }

    /// Finds the picture of a project: from memory, from the disk, or by drawing it.
    func want(_ p: ProjectInfo, _ store: ProjectStore) {
        guard asked[p.id] != p.modified, !same(notes[p.id]?.modified, p.modified) else { return }
        asked[p.id] = p.modified
        let id = p.id, have = images[id] != nil
        DispatchQueue.global(qos: .userInitiated).async {
            let note = (try? Data(contentsOf: Posters.file(id, "json"))).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
            let picture = have || note?.empty ?? true ? nil : NSImage(contentsOf: Posters.file(id, "jpg"))
            // Decoded here, so that the first drawing doesn't have to.
            _ = picture?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            nonisolated(unsafe) let image = picture
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                if let image { self.images[id] = image }
                if let note { self.notes[id] = note; self.agents[id] = note.agent }
                guard !self.same(note?.modified, p.modified) else { return }
                self.paint { try store.load(id) }
            } }
        }
    }

    /// Project files keep whole seconds.
    private func same(_ a: Date?, _ b: Date) -> Bool { a.map { abs($0.timeIntervalSince(b)) < 1.5 } ?? false }

    private func paint(_ p: Project) { paint { p } }

    private func paint(_ get: @escaping @Sendable () throws -> Project) {
        let painter = self.painter ?? Painter()
        self.painter = painter
        rest?.cancel()
        painter.queue.async {
            guard let p = try? get() else { return }
            let image = painter.poster(p), last = p.log.last
            // An agent writes down what it does just before the project is stored; what a person does isn't written down.
            let note = Note(modified: p.modified, agent: last.flatMap { p.modified.timeIntervalSince($0.at) < 3 ? $0.who : nil }, empty: image == nil), id = p.id
            try? FileManager.default.createDirectory(at: Posters.folder, withIntermediateDirectories: true)
            if let image { try? RenderEngine.write(image, to: Posters.file(id, "jpg"), quality: 0.86) } else { try? FileManager.default.removeItem(at: Posters.file(id, "jpg")) }
            if let d = try? JSONEncoder().encode(note) { try? d.write(to: Posters.file(id, "json"), options: .atomic) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.images[id] = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width / 2, height: $0.height / 2)) }
                self.notes[id] = note
                self.agents[id] = note.agent
                // The engine and its open files go when nothing was drawn for a while.
                let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.painter = nil } }
                self.rest?.cancel()
                self.rest = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
            } }
        }
    }
}

/// Draws the posters with an engine of its own, one after another.
private final class Painter: @unchecked Sendable {
    let queue = DispatchQueue(label: "vfx.posters", qos: .utility)
    private lazy var engine: RenderEngine = { let m = Mixer(); return RenderEngine(media: MediaPool(), sound: m, subjects: SubjectFinder()) }()

    /// A frame of the project at a telling moment. nil when there is nothing to see in it.
    func poster(_ p: Project) -> CGImage? {
        let c = p.mainComp, d = c.duration
        guard c.clips.contains(where: { $0.enabled && $0.kind.isVisual }), d > 0 else { return nil }
        // A look at a few moments, small: openings and endings are often black, so the liveliest one is taken.
        let small = 96 / Double(max(c.width, c.height))
        let times = [0.42, 0.25, 0.6, 0.12, 0.78, 0.9].map { c.snapToFrame(d * $0) }
        var best = (t: times[0], score: -1.0)
        for (i, t) in times.enumerated() {
            guard let o = try? engine.render(p, at: t, scale: small, draft: true) else { continue }
            let s = Painter.life(o.texture) * (1 - Double(i) * 0.04)
            if s > best.score { best = (t, s) }
        }
        return try? engine.image(p, at: best.t, scale: 640 / Double(max(c.width, c.height))).image
    }

    /// How much there is to see: contrast and color, less when it is nearly black or white.
    private static func life(_ t: MTLTexture) -> Double {
        guard let i = RenderEngine.image(t), let d = i.dataProvider?.data as Data? else { return 0 }
        var sum = 0.0, squares = 0.0, color = 0.0, n = 0.0
        for y in stride(from: 0, to: i.height, by: 2) {
            for x in stride(from: 0, to: i.width, by: 2) {
                let k = y * i.bytesPerRow + x * 4, b = Double(d[k]), g = Double(d[k + 1]), r = Double(d[k + 2])
                let l = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
                sum += l; squares += l * l; n += 1
                color += (max(r, g, b) - min(r, g, b)) / 255
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n, spread = max(0, squares / n - mean * mean).squareRoot()
        return (spread + 0.25 * color / n) * (1 - abs(mean - 0.45) * 0.8)
    }
}
