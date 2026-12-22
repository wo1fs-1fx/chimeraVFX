import AppKit
import Foundation
import Observation
import VFXCore
import VFXRender

/// Exports run in the background, one after another, each on a copy of the project: editing goes on meanwhile.
@MainActor @Observable
final class ExportQueue {
    @MainActor @Observable
    final class Job: Identifiable {
        enum State { case waiting, running, done(Exporter.Result), failed(String), stopped }
        let id = UUID().uuidString
        let project: Project
        let comp: ID
        let settings: ExportSettings
        /// Where it goes. After the export: where it is.
        fileprivate(set) var url: URL
        fileprivate(set) var state = State.waiting
        fileprivate(set) var progress = 0.0
        /// Seconds to go, once that can be told.
        fileprivate(set) var left: Double?
        /// The frame it is at.
        fileprivate(set) var picture: CGImage?
        @ObservationIgnored fileprivate var began = Date()
        @ObservationIgnored fileprivate let stop = Stop()
        var name: String { url.lastPathComponent }

        init(_ project: Project, _ comp: ID, _ settings: ExportSettings, _ url: URL) { self.project = project; self.comp = comp; self.settings = settings; self.url = url }
    }

    /// Set from the main thread, read by the one that exports.
    fileprivate final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }

    @ObservationIgnored weak var model: AppModel?
    /// Oldest first; finished ones stay until they are cleared away.
    private(set) var jobs: [Job] = []
    var running: Job? { jobs.first { if case .running = $0.state { return true }; return false } }
    var waiting: [Job] { jobs.filter { if case .waiting = $0.state { return true }; return false } }
    var hasFailed: Bool { finished.contains { if case .failed = $0.state { return true }; return false } }
    var finished: [Job] { jobs.filter { switch $0.state { case .done, .failed: return true; default: return false } } }

    /// A name nothing has yet, not even an export that is still to come.
    func freeName(_ url: URL) -> URL {
        func key(_ u: URL) -> String { u.resolvingSymlinksInPath().path.lowercased() }
        let coming = Set((waiting + [running].compactMap { $0 }).map { key($0.url) })
        let folder = url.deletingLastPathComponent(), ending = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)", base = String(url.lastPathComponent.dropLast(ending.count))
        var u = url, n = 2
        while FileManager.default.fileExists(atPath: u.path) || coming.contains(key(u)) { u = folder.appendingPathComponent("\(base) \(n)\(ending)"); n += 1 }
        return u
    }

    func add(_ project: Project, comp: ID, _ settings: ExportSettings, to url: URL) {
        jobs.append(Job(project, comp, settings, url))
        next()
    }

    func stop(_ j: Job) {
        j.stop.set()
        if case .waiting = j.state { j.state = .stopped; jobs.removeAll { $0.id == j.id } }
    }

    func stopAll() { for j in jobs { stop(j) } }

    func clear() { jobs.removeAll { switch $0.state { case .done, .failed, .stopped: return true; default: return false } } }

    private func next() {
        guard running == nil, let j = waiting.first else { return }
        j.state = .running
        j.began = Date()
        let p = j.project, comp = j.comp, s = j.settings, url = j.url, stop = j.stop
        let start = (try? ExportPlan(p, comp: comp, s))?.start ?? 0, length = (try? ExportPlan(p, comp: comp, s))?.seconds ?? 0
        let window = s.format.hasPicture ? LiveFrame(p, comp) : nil
        DispatchQueue.global(qos: .userInitiated).async {
            // Tools of its own, so it doesn't fight the viewer over them.
            let mixer = Mixer()
            var told = 0.0
            let r = Result {
                try Exporter.export(p, comp: comp, to: url, s, media: MediaPool(), sound: mixer, subjects: SubjectFinder()) { x in
                    let now = CACurrentMediaTime()
                    if now - told > 0.1 || x >= 1 {
                        told = now
                        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                            self?.moved(j, x)
                            // Only while somebody looks: it takes time from the export.
                            if self?.model?.panels.over == .exports { window?.show(start + x * length) { image in DispatchQueue.main.async { MainActor.assumeIsolated { j.picture = image } } } }
                        } }
                    }
                    return !stop.isSet
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.finish(j, r) } }
        }
    }

    private func moved(_ j: Job, _ x: Double) {
        j.progress = max(j.progress, x)
        let spent = Date().timeIntervalSince(j.began)
        // The first frames say little: files are still being opened.
        if spent > 1.5, x > 0.02 {
            let l = spent / x * (1 - x)
            j.left = j.left.map { $0 * 0.8 + l * 0.2 } ?? l
        }
        if !Saved.testing { NSApp.dockTile.badgeLabel = "\(Int(x * 100)) %" }
    }

    private func finish(_ j: Job, _ r: Result<Exporter.Result, Error>) {
        if !Saved.testing { NSApp.dockTile.badgeLabel = nil }
        switch r {
        case .success(let done):
            j.state = .done(done)
            j.url = done.url
            j.progress = 1
            let u = done.url, trouble = done.problems.count
            let text = "“\(u.lastPathComponent)” is ready." + (trouble > 0 ? " \(trouble == 1 ? "One thing" : "\(trouble) things") in it couldn’t be drawn as it should." : "")
            var buttons = [AppModel.Toast.Button(title: "Show in Finder") { Finder.show([u]) }]
            if j.settings.format != .png { buttons.append(.init(title: "Play") { Finder.open(u) }) }
            model?.say(text, bad: trouble > 0, buttons)
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        case .failure(let e):
            if j.stop.isSet {
                j.state = .stopped
                jobs.removeAll { $0.id == j.id }
                model?.say("The export was stopped.")
            } else {
                j.state = .failed(e.localizedDescription)
                // The bubble says why.
                let m = model, open = m?.panels.over == .exports
                m?.say("“\(j.name)” could not be exported.", bad: true, open ? [] : [.init(title: "Why?") { m?.panels.over = .exports }])
            }
        }
        // Only the last few are worth remembering.
        while finished.count > 6, let old = finished.first { jobs.removeAll { $0.id == old.id } }
        next()
    }
}

/// Draws the frame an export is at, small, now and then.
private final class LiveFrame: @unchecked Sendable {
    private let project: Project, comp: ID, scale: Double
    private let queue = DispatchQueue(label: "vfx.export.picture", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false, last = 0.0
    private lazy var engine = RenderEngine(media: MediaPool(), sound: Mixer(), subjects: SubjectFinder())

    init(_ p: Project, _ c: ID) {
        project = p; comp = c
        scale = p.comp(c).map { 480 / Double(max(1, $0.width, $0.height)) } ?? 0.25
    }

    func show(_ t: Double, _ done: @escaping @Sendable (CGImage) -> Void) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        guard !busy, now - last > 0.6 else { return }
        busy = true; last = now
        queue.async { [self] in
            let i = try? engine.image(project, comp: comp, at: t, scale: min(1, scale)).image
            lock.lock(); busy = false; lock.unlock()
            if let i { done(i) }
        }
    }
}

/// "12 s left", "3 min left".
func leftText(_ s: Double?) -> String {
    guard let s else { return "Starting…" }
    return s < 1.5 ? "Almost done" : (s < 55 ? "\(Int(s.rounded(.up))) s left" : (s < 3570 ? "\(Int((s / 60).rounded(.up))) min left" : String(format: "%d h %02d min left", Int(s) / 3600, Int(s) / 60 % 60)))
}
