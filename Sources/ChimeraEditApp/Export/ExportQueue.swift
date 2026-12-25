import AppKit
import EditAgent
import EditCore
import EditRender
import Foundation
import Observation

/// Exports run in the background, one after another, each on a copy of the project: editing goes on meanwhile.
/// Those that agents start are shown here as well.
@MainActor @Observable
final class ExportQueue {
    @MainActor @Observable
    final class Job: Identifiable {
        enum State { case waiting, running, done(Exporter.Result), failed(String), stopped }
        let id: String
        /// The agent that started it; nil for the person's own.
        let who: String?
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
        /// It was told to stop. Some formats take a moment.
        fileprivate(set) var isStopping = false
        @ObservationIgnored fileprivate var began = Date()
        @ObservationIgnored fileprivate let stop = Stop()
        /// Draws the frame it is at. Made when somebody looks for the first time.
        @ObservationIgnored fileprivate lazy var window = settings.format.hasPicture ? LiveFrame(project, comp) : nil
        @ObservationIgnored private lazy var plan = try? ExportPlan(project, comp: comp, settings)
        /// It may have to wait until it is known how a camera moved.
        @ObservationIgnored private(set) lazy var steadies = settings.format.hasPicture && project.comps.contains { $0.clips.contains { $0.effects.contains { $0.type == Steadying.effect && $0.enabled } } }
        var name: String { url.lastPathComponent }
        var isRunning: Bool { if case .running = state { return true }; return false }

        init(_ project: Project, _ comp: ID, _ settings: ExportSettings, _ url: URL, who: String? = nil, id: String = UUID().uuidString) {
            self.project = project; self.comp = comp; self.settings = settings; self.url = url; self.who = who; self.id = id
        }

        fileprivate func look() {
            window?.show((plan?.start ?? 0) + progress * (plan?.seconds ?? 0)) { i in DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.picture = i } } }
        }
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
    /// One of the person's and one of the agents' can run at the same time.
    var running: [Job] { jobs.filter(\.isRunning) }
    /// The next one of the person's has to wait.
    var isBusy: Bool { jobs.contains { $0.who == nil && $0.isRunning } }
    var waiting: [Job] { jobs.filter { if case .waiting = $0.state { return true }; return false } }
    var hasFailed: Bool { finished.contains { if case .failed = $0.state { return true }; return false } }
    var finished: [Job] { jobs.filter { switch $0.state { case .done, .failed: return true; default: return false } } }

    /// Whether an export that isn't over needs a project, and the files that lie beside it.
    func needs(_ id: ID) -> Bool { (running + waiting).contains { $0.project.id == id } }

    func add(_ project: Project, comp: ID, _ settings: ExportSettings, to url: URL) {
        jobs.append(Job(project, comp, settings, url))
        // No other export takes the name meanwhile.
        Exporter.promise(url)
        next()
    }

    func stop(_ j: Job) {
        if j.who != nil { engine?.stopExport(j.id) }
        j.stop.set()
        j.isStopping = true
        guard case .waiting = j.state else { return }
        j.state = .stopped
        jobs.removeAll { $0.id == j.id }
        if j.who == nil { Exporter.release(j.url) }
    }

    func stopAll() { for j in jobs { stop(j) } }

    func clear() { jobs.removeAll { switch $0.state { case .done, .failed, .stopped: return true; default: return false } } }

    @ObservationIgnored private var engine: CommandEngine?

    /// Shows what agents export with these commands.
    func follow(_ e: CommandEngine) {
        engine = e
        e.exportNews = { n in DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.heard(n) } } }
    }

    private func heard(_ n: ExportNews) {
        if case .waiting = n.state { jobs.append(Job(n.project, n.comp, n.settings, n.url, who: n.who, id: n.id)) }
        guard let j = jobs.first(where: { $0.id == n.id }) else { return }
        switch n.state {
        case .waiting: break
        case .running(let x):
            if !j.isRunning { j.state = .running; j.began = Date() }
            moved(j, x)
        case .done(let r): finish(j, .done(r))
        case .failed(let why): finish(j, .failed(why))
        case .stopped: finish(j, .stopped)
        }
    }

    private func next() {
        guard !isBusy, let j = waiting.first(where: { $0.who == nil }) else { return }
        j.state = .running
        j.began = Date()
        let p = j.project, comp = j.comp, s = j.settings, url = j.url, stop = j.stop
        DispatchQueue.global(qos: .userInitiated).async {
            // Tools of its own, so it doesn't fight the viewer over them.
            let mixer = Mixer()
            var told = 0.0
            let r = Result {
                try Exporter.export(p, comp: comp, to: url, s, media: MediaPool(.export), sound: mixer, subjects: SubjectFinder()) { x in
                    let now = CACurrentMediaTime()
                    if now - told > 0.1 || x >= 1 {
                        told = now
                        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.moved(j, x) } }
                    }
                    return !stop.isSet
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                switch r {
                case .success(let r): self?.finish(j, .done(r))
                case .failure(let e): self?.finish(j, stop.isSet ? .stopped : .failed(e.localizedDescription))
                }
            } }
        }
    }

    private func moved(_ j: Job, _ x: Double) {
        // (What it waited for before the first frame says nothing about how long the others take.)
        if j.progress == 0, x > 0 { j.began = Date() }
        j.progress = max(j.progress, x)
        let spent = Date().timeIntervalSince(j.began)
        // The first frames say little: files are still being opened.
        if spent > 1.5, x > 0.02 {
            let l = spent / x * (1 - x)
            j.left = j.left.map { $0 * 0.8 + l * 0.2 } ?? l
        }
        // Only while somebody looks: it takes time from the export.
        if model?.panels.over == .exports { j.look() }
        if !Saved.testing { NSApp.dockTile.badgeLabel = "\(Int(x * 100)) %" }
    }

    private func finish(_ j: Job, _ end: Job.State) {
        if !Saved.testing { NSApp.dockTile.badgeLabel = nil }
        if j.who == nil { Exporter.release(j.url) }
        j.state = end
        // Only a running one shows its picture: the last few in the list would keep an engine each for nothing.
        j.window = nil
        switch end {
        case .done(let done):
            j.url = done.url
            j.progress = 1
            let u = done.url, trouble = done.problems.count
            let text = (j.who.map { "\($0) exported “\(u.lastPathComponent)”." } ?? "“\(u.lastPathComponent)” is ready.") + (trouble > 0 ? " \(trouble == 1 ? "One thing" : "\(trouble) things") in it couldn’t be drawn as it should." : "")
            var buttons = [AppModel.Toast.Button(title: "Show in Finder") { Finder.show([u]) }]
            if j.settings.format != .png { buttons += [.init(title: "Play") { Finder.open(u) }, .init(title: "Share…") { Finder.share(u) }] }
            model?.say(text, bad: trouble > 0, buttons)
            // (Agents make many of them, and the person at the Mac is doing something else.)
            if j.who == nil, let app = NSApp, !app.isActive, !Saved.testing { app.requestUserAttention(.informationalRequest) }
        case .failed:
            // The bubble says why.
            let m = model, open = m?.panels.over == .exports
            m?.say("“\(j.name)” could not be exported.", bad: true, open ? [] : [.init(title: "Why?") { m?.panels.over = .exports }])
        default:
            jobs.removeAll { $0.id == j.id }
            model?.say("The export was stopped.")
        }
        // Only the last few are worth remembering.
        while finished.count > 6, let old = finished.first { jobs.removeAll { $0.id == old.id } }
        next()
    }
}

/// Draws the frame an export is at, small, now and then.
private final class LiveFrame: @unchecked Sendable {
    private let project: Project, comp: ID, scale: Double
    private let queue = DispatchQueue(label: "chimeraedit.export.picture", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false, last = 0.0
    private lazy var engine = RenderEngine(media: MediaPool(.stills), sound: Mixer(), subjects: SubjectFinder())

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
func leftText(_ s: Double) -> String {
    s < 1.5 ? "Almost done" : (s < 55 ? "\(Int(s.rounded(.up))) s left" : (s < 3570 ? "\(Int((s / 60).rounded(.up))) min left" : String(format: "%d h %02d min left", Int(s) / 3600, Int(s) / 60 % 60)))
}
