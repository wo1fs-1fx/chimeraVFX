import Foundation
import VFXCore
import VFXRender

/// How an export goes that a command started, for whoever wants to show it.
public struct ExportNews: Sendable {
    public enum State: Sendable { case waiting, running(Double), done(Exporter.Result), failed(String), stopped }
    public let id: String
    public let who: String
    public let project: Project
    public let comp: ID
    public let settings: ExportSettings
    public let url: URL
    public let state: State
}

/// Exports run in the background, one after the other, and can be asked about and stopped.
final class Exports: @unchecked Sendable {
    enum State: String { case waiting, running, done, failed, cancelled }

    struct Job {
        let id: String
        let project: ID
        let title: String
        let url: URL
        /// Others were on their way when it was asked for.
        let isBehind: Bool
        var state = State.waiting
        var progress = 0.0
        var began: Date?
        var ended: Date?
        var bytes = 0
        var seconds = 0.0
        /// What could not be drawn as it should, or why it failed.
        var problems: [String] = []
        var isOver: Bool { state != .waiting && state != .running }

        var text: String {
            switch state {
            case .waiting: return "Export \(id) (\(title)) \(isBehind ? "waits for the one before it" : "is starting"). It will be \(url.path)"
            case .running:
                let left = began.flatMap { b in progress > 0.02 ? Date().timeIntervalSince(b) * (1 - progress) / progress : nil }
                return "Export \(id) (\(title)) is at \(Int(progress * 100)) %\(left.map { ", about \(Int($0.rounded(.up))) s left" } ?? ""). It will be \(url.path)"
            case .done: return "Exported \(title) to \(url.path) (\(Show.seconds(seconds)), \(Show.size(bytes))\(began.flatMap { b in ended.map { ", in \(Show.seconds($0.timeIntervalSince(b)))" } } ?? ""))."
            case .failed: return "Export \(id) (\(title)) failed: \(problems.first ?? "unknown reason")"
            case .cancelled: return "Export \(id) (\(title)) was stopped; no file was left behind."
            }
        }

        var json: JSON {
            var o: [String: JSON] = ["export": .string(id), "project": .string(project), "state": .string(state.rawValue), "progress": .number((progress * 100).rounded() / 100), "file": .string(url.path)]
            if state == .done { o["bytes"] = .num(bytes); o["seconds"] = .number(seconds.tidy) }
            return .object(o)
        }
    }

    private let lock = NSCondition()
    private var jobs: [Job] = []
    private var stopped: Set<String> = []
    private let queue = DispatchQueue(label: "chimeravfx.exports", qos: .userInitiated)
    /// Hears of every export that begins, moves on or ends. Called from any thread, some ten times a second. Set once, before the first command.
    var news: (@Sendable (ExportNews) -> Void)?

    /// Letters and digits that can't be mistaken for each other.
    static func newID() -> String { String((0..<4).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement() ?? "x" }) }

    func start(_ p: Project, comp: ID, to url: URL, _ s: ExportSettings, who: String, id: String = newID()) -> Job {
        let job = Job(id: id, project: p.id, title: "“\(p.name)”", url: url, isBehind: busy)
        @Sendable func tell(_ state: ExportNews.State) { news?(ExportNews(id: id, who: who, project: p, comp: comp, settings: s, url: url, state: state)) }
        lock.lock(); jobs.append(job); lock.unlock()
        tell(.waiting)
        queue.async { [self] in
            change(id) { if $0.state == .waiting { $0.state = .running; $0.began = Date() } }
            guard let j = self[id], j.state == .running else { return tell(.stopped) }
            var told = 0.0
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Its own decoders and mixer, so pictures for agents don't wait for it.
                let mixer = Mixer()
                let r = try Exporter.export(p, comp: comp, to: url, s, media: MediaPool(), sound: mixer, subjects: SubjectFinder()) { k in
                    self.change(id) { $0.progress = k.clamped(0, 1) }
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - told > 0.1 { told = now; tell(.running(k.clamped(0, 1))) }
                    return !self.isStopped(id)
                }
                tell(.done(r))
                change(id) { $0.state = .done; $0.progress = 1; $0.bytes = r.bytes; $0.seconds = r.seconds; $0.problems = Set(r.problems.values).sorted() }
            } catch {
                let why = Show.error(error)
                tell(isStopped(id) ? .stopped : .failed(why))
                change(id) { if self.stopped.contains(id) { $0.state = .cancelled } else { $0.state = .failed; $0.problems = [why] } }
            }
            change(id) { $0.ended = Date() }
        }
        return job
    }

    private func isStopped(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return stopped.contains(id) }

    private func change(_ id: String, _ f: (inout Job) -> Void) {
        lock.lock()
        if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) }
        lock.broadcast()
        lock.unlock()
    }

    subscript(_ id: String) -> Job? { lock.lock(); defer { lock.unlock() }; return jobs.first { $0.id == id } }
    var all: [Job] { lock.lock(); defer { lock.unlock() }; return jobs }
    var busy: Bool { all.contains { !$0.isOver } }

    /// Waits until it is over, or for some seconds, telling how it goes.
    @discardableResult func wait(_ id: String, _ seconds: Double, news: (Double, String) -> Void = { _, _ in }) -> Job? {
        let end = Date().addingTimeInterval(seconds)
        var told = -1.0
        while let j = self[id], !j.isOver, Date() < end {
            if j.progress >= told + 0.01 { told = j.progress; news(j.progress, "Exporting \(Int(j.progress * 100)) %") }
            lock.lock()
            lock.wait(until: min(end, Date().addingTimeInterval(0.5)))
            lock.unlock()
        }
        return self[id]
    }

    func stop(_ id: String) {
        lock.lock()
        stopped.insert(id)
        if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state == .waiting { jobs[i].state = .cancelled; jobs[i].ended = Date() }
        lock.broadcast()
        lock.unlock()
    }

    @discardableResult func cancel(_ id: String) -> Job? { stop(id); return wait(id, 10) }

    // MARK: Where files go

    /// ~/Movies/chimeraVFX, or a folder next to the projects when those are kept elsewhere.
    static var folder: URL {
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] != nil { return Places.home.appendingPathComponent("Movies", isDirectory: true) }
        return FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("chimeraVFX", isDirectory: true)
    }

    /// The same path with a number behind it when something is there already (or is going to be).
    func free(_ url: URL) -> URL {
        let coming = Swift.Set(all.filter { !$0.isOver }.map(\.url.path)), base = url.deletingPathExtension().path, ext = url.pathExtension
        var u = url, n = 2
        while FileManager.default.fileExists(atPath: u.path) || coming.contains(u.path) { u = URL(fileURLWithPath: "\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1 }
        return u
    }
}
