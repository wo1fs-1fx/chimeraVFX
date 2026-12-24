import EditCore
import EditRender
import Foundation
import os
import UniformTypeIdentifiers

/// What files turned out to be that somebody brought. They are looked at in the background, before anything is changed.
struct Intake: Sendable {
    /// The files themselves, and those in folders.
    let files: [URL]
    private(set) var found: [MediaItem] = []
    /// macOS can't open these, but copies can be made that it can.
    private(set) var foreign: [URL] = []
    /// What can't be used, or not all of it, and why.
    private(set) var problems: [String] = []
    /// How many can't be used at all.
    private(set) var lost = 0

    /// - Parameters:
    ///   - project: whose files they become. nil: there is none yet.
    ///   - begin: hears how many files there are.
    ///   - one: runs after each of them, except for the last.
    init(_ urls: [URL], for project: ID?, begin: (Int) -> Void = { _ in }, one: @escaping @Sendable () -> Void = {}) {
        // (Someone who drags all that lies on a camera's card doesn't mean those.)
        let all = MediaProbe.expand(urls), meant = all.filter { !MediaProbe.sidecars.contains($0.pathExtension.lowercased()) }
        files = meant.isEmpty ? all : meant
        begin(files.count)
        if files.isEmpty { problems = ["There are no videos, pictures or sounds in there."] }
        // Four at a time: opening a video takes a moment.
        let looks = OSAllocatedUnfairLock(initialState: [Int: Result<MediaItem, Error>]()), q = OperationQueue(), count = files.count
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        for (i, u) in files.enumerated() {
            q.addOperation {
                let r = Result { try project.map { try AppModel.item(from: u, for: $0) } ?? MediaProbe.inspect(u) }
                if looks.withLock({ $0[i] = r; return $0.count }) < count { one() }
            }
        }
        q.waitUntilAllOperationsAreFinished()
        for (i, u) in files.enumerated() {
            switch looks.withLock({ $0[i] }) {
            case .success(let m)?:
                found.append(m)
                if let f = MediaProbe.flaw(m, project: project ?? "") { problems.append(f) }
            case .failure(let e)?:
                if MediaProbe.converter != nil, MediaProbe.needsConversion(u) { foreign.append(u) } else { problems.append(MediaWords.why(e, u)); lost += 1 }
            case nil: break
            }
        }
    }

    /// What to say when another program didn't hand over all it had promised.
    static func missing(_ lost: Int, of all: Int, _ why: String) -> String { "\(all == 1 ? "The file" : lost == all ? "The files" : "\(max(1, lost)) of the \(all) files") didn’t arrive. \(why)" }

    /// Files with subtitles.
    static func isCaptions(_ u: URL) -> Bool { ["srt", "vtt"].contains(u.pathExtension.lowercased()) }
    static let captions = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
    /// The subtitles among some files. A drone's notes about its flight are none, but someone who brings only them hears that.
    static func captions(in all: [URL]) -> URL? { all.first { isCaptions($0) && (all.count == 1 || !Captions.isFlightLog($0)) } }
}

extension AppModel {
    /// Files on their way from another program: they count as being imported, though it can take a while until they are there (Photos
    /// fetches what is in iCloud first).
    func wait(for p: Promised, then: @escaping ([URL]) -> Void) {
        guard let home = project else { return }
        let n = p.kinds.count
        importing += n
        p.receive { [weak self] files, why in
            guard let self else { return }
            defer { self.importing -= n }
            guard self.project?.id == home.id else { return self.say("“\(home.name)” was closed before its files were ready.", bad: true) }
            if !files.isEmpty { then(files) }
            if let why { self.say(Intake.missing(n - files.count, of: n, why), bad: true) }
        }
    }

    /// Says what didn't work. Of many files, which ones and why comes with a click.
    func tell(_ i: Intake) {
        guard let first = i.problems.first else { return }
        let n = i.problems.count, cut = n - i.lost, all = i.files.count
        if n == 1 { return say(first, bad: true) }
        let title = i.lost == all ? "None of the \(all) files can be used." : i.lost == 0 ? "\(cut) of the \(all) files are cut off." : "\(i.lost) of the \(all) files can’t be used\(cut == 0 ? "" : ", and \(cut) \(cut == 1 ? "is" : "are") cut off")."
        let list = i.problems.prefix(12).map { "•  " + $0.gist }.joined(separator: "\n") + (n > 12 ? "\n… and \(n - 12) more" : "")
        say(title, bad: true, [.init(title: "Show Why") { [weak self] in self?.panels.question = Question(title: title, text: list, button: "OK", cancel: "") {} }])
    }
}
