import AppKit
import EditAgent
import EditCore
import EditRender
import Foundation
import Observation
import SwiftUI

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
    /// Cards that are on the screen without a picture. The newest project comes first.
    @ObservationIgnored private var bare: [ID: (modified: Date, get: @Sendable () throws -> Project)] = [:]
    /// Whether somebody can see the window. Pictures that nobody would see wait until somebody can.
    @ObservationIgnored var visible = true { didSet { if visible, !oldValue { next(); touchUp() } } }
    @ObservationIgnored private var busy = false
    /// What was just read from the disk and isn't on the screen yet.
    @ObservationIgnored private var arrived: [(id: ID, image: NSImage?, note: Note?)] = []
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
            if let last = self.open, last.id != p?.id { self.bare[last.id] = (last.modified, { last }); self.next() }
            self.open = p
            guard let p else { return }
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if self?.open?.modified == p.modified { self?.touchUp() } } }
            self.pause = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
        }
    }

    /// Draws the open project when its picture is an older one.
    private func touchUp() { if visible, let o = open, notes[o.id]?.modified != o.modified { paint(seen: false) { o } } }

    func forget(_ id: ID) {
        images[id] = nil; notes[id] = nil; agents[id] = nil; asked[id] = nil; bare[id] = nil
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
                if let note { self.notes[id] = note }
                self.show(id, image, note)
                guard !self.same(note?.modified, p.modified) else { return }
                self.bare[id] = (p.modified, { try store.load(id) })
                self.next()
            } }
        }
    }

    /// Pictures that come at about the same time go to the screen together: every time, all the cards look for theirs.
    private func show(_ id: ID, _ image: NSImage?, _ note: Note?) {
        if arrived.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                var pictures = self.images, who = self.agents
                for a in self.arrived { if let i = a.image { pictures[a.id] = i }; if let n = a.note { who[a.id] = n.agent } }
                self.arrived = []
                self.images = pictures
                if who != self.agents { self.agents = who }
            } }
        }
        arrived.append((id, image, note))
    }

    private func next() {
        guard !busy, visible, let (id, p) = bare.max(by: { $0.value.modified < $1.value.modified }) else { return }
        busy = true
        bare[id] = nil
        paint(seen: true, p.get)
    }

    /// Project files keep whole seconds.
    private func same(_ a: Date?, _ b: Date) -> Bool { a.map { abs($0.timeIntervalSince(b)) < 1.5 } ?? false }

    /// "seen": the card is on the screen without its picture. A busy Mac lets less urgent work wait for minutes.
    private func paint(seen: Bool, _ get: @escaping @Sendable () throws -> Project) {
        let painter = self.painter ?? Painter()
        self.painter = painter
        rest?.cancel()
        painter.queue.async(qos: seen ? .userInitiated : .utility, flags: .enforceQoS) {
            defer { if seen { DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.busy = false; self?.next() } } } }
            guard let p = try? get() else { return }
            let image = painter.poster(p), last = p.log.last
            // An agent writes down what it does just before the project is stored; what a person does isn't written down.
            let note = Note(modified: p.modified, agent: last.flatMap { p.modified.timeIntervalSince($0.at) < 3 ? $0.who : nil }, empty: image == nil), id = p.id
            try? FileManager.default.createDirectory(at: Posters.folder, withIntermediateDirectories: true)
            if let image { try? RenderEngine.write(image, to: Posters.file(id, "jpg"), quality: 0.86) } else { try? FileManager.default.removeItem(at: Posters.file(id, "jpg")) }
            if let d = try? JSONEncoder().encode(note) { try? Files.write(d, to: Posters.file(id, "json"), lasting: false) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                withAnimation(.easeOut(duration: 0.18)) { self.images[id] = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width / 2, height: $0.height / 2)) } }
                self.notes[id] = note
                if self.agents[id] != note.agent { self.agents[id] = note.agent }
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
    let queue = DispatchQueue(label: "chimeraedit.posters")
    private lazy var engine: RenderEngine = { let m = Mixer(); return RenderEngine(media: MediaPool(stills: true), sound: m, subjects: SubjectFinder()) }()

    /// A frame of the project at a telling moment. nil when there is nothing to see in it.
    func poster(_ p: Project) -> CGImage? {
        let c = p.mainComp, d = c.duration, used = c.clips.filter(\.enabled)
        guard d > 0, !used.isEmpty else { return nil }
        guard used.contains(where: \.kind.isVisual) else { return used.contains { $0.kind == .audio } ? Painter.bars(p, c) : nil }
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

    /// Of a project with nothing but sound: how that goes, in the color sound has on the timeline.
    private static func bars(_ p: Project, _ c: Comp) -> CGImage? {
        let w = 640, h = 360, n = 60, pitch = 8
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.setFillColor(Theme.well.cgColor)
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.setFillColor((Theme.kinds[.audio]?.edge ?? Theme.ice).cgColor)
        let mixer = Mixer(), left = (w - n * pitch + pitch / 2) / 2
        for i in 0..<n {
            let tall = max(4, (CGFloat(SoundPreview.level(mixer, p, c, i, of: n)) * 210 / 2).rounded() * 2)
            g.addPath(CGPath(roundedRect: CGRect(x: CGFloat(left + i * pitch), y: (CGFloat(h) - tall) / 2, width: 4, height: tall), cornerWidth: 2, cornerHeight: 2, transform: nil))
        }
        g.fillPath()
        return g.makeImage()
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
