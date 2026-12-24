import AppKit
import Combine
import EditCore
import EditRender
import Observation
import os

// Files macOS can't open, like the MKVs of screen recorders and WebM videos from the web. If ffmpeg is installed and the person says yes, it
// makes copies that can be edited.

/// Copies being made of some files. The library shows how far they are, and the start screen when there is no project yet.
@MainActor @Observable
final class Conversion {
    let files: [URL]
    let project: ID?
    private(set) var index = 0
    private(set) var share = 0.0
    fileprivate let then: ([URL]) -> Void
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored fileprivate var quits: AnyCancellable?

    init(_ files: [URL], for project: ID?, then: @escaping ([URL]) -> Void) {
        self.files = files; self.project = project; self.then = then
    }

    var words: String { files.count == 1 ? "Converting “\(files[0].lastPathComponent)”" : "Converting \(index + 1) of \(files.count)" }
    /// How much of everything is done.
    var whole: Double { (Double(index) + share) / Double(max(1, files.count)) }
    var percent: String { "\(Int(whole * 100)) %" }

    func stop() { stopped.withLock { $0 = true } }
    nonisolated var isStopped: Bool { stopped.withLock { $0 } }

    fileprivate func note(_ i: Int, _ s: Double) { index = i; share = s }
}

extension AppModel {
    /// Asks whether copies should be made of some files, and hands them over when they are ready.
    func offerToConvert(_ files: [URL], then: @escaping ([URL]) -> Void) {
        let one = files.count == 1, home = project?.id
        panels.question = Question(title: "Convert \(one ? "“\(files[0].lastPathComponent)”" : "\(files.count) files")?",
                                   text: "macOS can’t open \(one ? "it" : "them") as \(one ? "it is. A copy" : "they are. Copies") that can be edited \(one ? "is" : "are") kept with the project. Your file\(one ? " stays" : "s stay") untouched.",
                                   button: "Convert") { [weak self] in
            guard let self, self.project?.id == home else { return }
            self.conversions.append(Conversion(files, for: home, then: then))
            if self.conversions.count == 1 { self.convertNext() }
        }
    }

    private func convertNext() {
        guard let c = conversions.first else { return }
        // (Without a project they go to a folder for a while: a new project takes over what it finds there.)
        let files = c.files, folder = c.project.map(Places.assets) ?? FileManager.default.temporaryDirectory.appendingPathComponent("chimeraEDIT \(UUID().uuidString)", isDirectory: true)
        // Quitting takes a running ffmpeg and its unfinished file along.
        let over = DispatchSemaphore(value: 0)
        c.quits = NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { _ in MainActor.assumeIsolated { c.stop() }; _ = over.wait(timeout: .now() + 2) }
        DispatchQueue.global(qos: .userInitiated).async {
            var made: [URL] = [], failed: [String] = []
            for (i, u) in files.enumerated() where !c.isStopped {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    made.append(try MediaProbe.convert(u, to: folder) { share in
                        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                            c.note(i, share)
                            if self?.project?.id != c.project { c.stop() }
                        } }
                        return !c.isStopped
                    })
                } catch { if !c.isStopped { failed.append("\(error)") } }
            }
            // Nobody would find them there.
            if c.isStopped { for u in c.project == nil ? [folder] : made { try? FileManager.default.removeItem(at: u) } }
            over.signal()
            let ready = made, problems = failed
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                c.quits = nil
                guard let self else { return }
                self.conversions.removeAll { $0 === c }
                if let p = problems.first { self.say(p, bad: true) }
                if !c.isStopped, !ready.isEmpty, self.project?.id == c.project { c.then(ready) }
                self.convertNext()
            } }
        }
    }
}
