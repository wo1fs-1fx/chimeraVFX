import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VFXCore
import VFXRender

/// Decoders, the mixer and a renderer for commands that look at things: made when they are first needed, let go when nobody asks for a while.
/// Drawing takes its turn here and never holds up commands that change projects.
final class Tools: @unchecked Sendable {
    private struct Kit { let pool: MediaPool, mixer: Mixer, subjects: SubjectFinder, engine: RenderEngine }
    private let lock = NSLock()
    private var kept: Kit?
    private var used = Date()
    private var probed: [String: (stamp: ProjectStore.Stamp, item: MediaItem)] = [:]

    private var kit: Kit {
        lock.lock(); defer { lock.unlock() }
        used = Date()
        if let kept { return kept }
        let pool = MediaPool(), mixer = Mixer(), subjects = SubjectFinder()
        let s = Kit(pool: pool, mixer: mixer, subjects: subjects, engine: RenderEngine(media: pool, sound: mixer, subjects: subjects))
        kept = s
        tidyLater()
        return s
    }
    var engine: RenderEngine { kit.engine }
    var mixer: Mixer { kit.mixer }

    private func tidyLater() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self else { return }
            lock.lock()
            let idle = Date().timeIntervalSince(used) > 55
            if idle { kept = nil }
            lock.unlock()
            if !idle { tidyLater() }
        }
    }

    // MARK: Pictures

    /// A frame of a composition, no larger than `side` pixels on its long side.
    func frame(_ p: Project, _ comp: ID, at t: Double, side: Int, transparent: Bool = false) throws -> (image: CGImage, problems: [ID: String]) {
        guard let c = p.comp(comp) else { throw CommandError("There is no composition “\(comp)”.") }
        let scale = min(1, Double(side) / Double(max(c.width, c.height)))
        return try engine.image(p, comp: comp, at: t, scale: scale, transparent: transparent)
    }

    /// A project that only shows one file, for looking at media with the same code that draws edits.
    static func stage(_ m: MediaItem, project: ID) -> Project {
        let w = m.width > 0 ? Double(m.width) : 1920, h = m.height > 0 ? Double(m.height) : 1080, k = min(1, 1920 / max(w, h))
        var p = Project(id: project, name: m.name, width: max(2, Int(w * k)), height: max(2, Int(h * k)), fps: m.fps > 0 ? m.fps : 30)
        p.media = [m]
        var c = Clip(id: "stage-\(m.id)", kind: m.kind == .image ? .image : .video, name: m.name, duration: m.duration > 0 ? m.duration : 5)
        c.media = m.id
        p.mainComp.clips = [c]
        return p
    }

    func picture(of m: MediaItem, project: ID, at t: Double, side: Int = 640) throws -> CGImage {
        let p = Tools.stage(m, project: project)
        let r = try frame(p, p.main, at: t, side: side)
        if let e = r.problems.values.first { throw CommandError(e) }
        return r.image
    }

    /// Notes about clips with an effect that looks for a person or a main thing, at a moment when there is none.
    func deserted(_ clips: [Clip], _ p: Project, _ c: Comp, at t: Double) -> [String] {
        let e = Evaluator(project: p, comp: c)
        return clips.filter { $0.enabled && $0.contains(t) && [.video, .image].contains($0.kind) }.compactMap { k in
            let looking = k.effects.compactMap { fx -> EffectDef? in
                guard fx.enabled, let d = EffectRegistry.shared[fx.type] else { return nil }
                return d.assets.contains { a in
                    switch a {
                    case .subject: return true
                    case .when(let needed, .subject): return needed(e.values(fx, d, clip: k, at: t - k.start))
                    default: return false
                    }
                } ? d : nil
            }.first
            guard let d = looking, let m = p.item(k.media), let f = kit.pool.frame(m, project: p.id, at: e.sourceTime(k, at: t - k.start), viewer: "\(c.id).\(k.id)", longSide: 1280) else { return nil }
            guard kit.subjects.subject(of: f, device: GPU.shared.device) == nil else { return nil }
            return "\(k.label): \(d.name) looks for a person or a thing that stands out, and at \(Show.time(t)) there is none, so all of the picture counts as background."
        }
    }

    /// The picture as a file in memory. JPEG gets smaller until it fits `limit` bytes: models have small mouths.
    static func encode(_ i: CGImage, png: Bool = false, limit: Int = 900_000) throws -> Data {
        func data(_ i: CGImage, _ type: UTType, _ q: Double) throws -> Data {
            let d = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(d, type.identifier as CFString, 1, nil) else { throw CommandError("The picture could not be written.") }
            CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            guard CGImageDestinationFinalize(to) else { throw CommandError("The picture could not be written.") }
            return d as Data
        }
        if png { return try data(i, .png, 1) }
        var out = Data()
        for q in [0.86, 0.75, 0.6, 0.45, 0.3] {
            out = try data(i, .jpeg, q)
            if out.count <= limit { return out }
        }
        return out
    }

    private var seen: [String: (stamp: ProjectStore.Stamp, footage: Analysis.Footage)] = [:]

    /// What a file shows, and its best moments. That takes seconds, so the same file is only looked through once.
    func footage(of m: MediaItem, project: ID) throws -> Analysis.Footage {
        guard let url = Places.file(m, project: project), let stamp = ProjectStore.Stamp(url) else { return try Analysis.describe(m, project: project) }
        lock.lock(); let known = seen[url.path]; lock.unlock()
        if let known, known.stamp == stamp { return known.footage }
        let f = try Analysis.describe(m, project: project)
        lock.lock(); seen[url.path] = (stamp, f); lock.unlock()
        return f
    }

    // MARK: Speech

    /// Writes down what is said in a file. Tests put in ears of their own.
    var listen: @Sendable (MediaItem, ID, String?) throws -> Captions = { try Analysis.transcribe($0, project: $1, language: $2) }
    private var heard: [String: (stamp: ProjectStore.Stamp, words: [Captions.Word])] = [:]

    /// The words in a file with their times. It takes a while, so the same file is only listened to once.
    func words(in m: MediaItem, project: ID, language: String?) throws -> [Captions.Word] {
        guard let url = Places.file(m, project: project), let stamp = ProjectStore.Stamp(url) else { throw CommandError("The file of \(m.label) is gone: \(m.path). Say where it is now with relink_media.") }
        let key = "\(url.path)|\(language ?? "")"
        lock.lock(); let known = heard[key]; lock.unlock()
        if let known, known.stamp == stamp { return known.words }
        let words = try listen(m, project, language).cues.flatMap(\.words)
        lock.lock(); heard[key] = (stamp, words); lock.unlock()
        return words
    }

    // MARK: Files

    /// What a file is. The same file is only looked at once. Waits a limited time, because macOS may ask for permission.
    func probe(_ path: String) throws -> MediaItem {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        return try Files.patiently("“\(url.lastPathComponent)”") { [self] in
            guard let stamp = ProjectStore.Stamp(url) else {
                throw CommandError(errno == EPERM || errno == EACCES ? "macOS doesn't allow reading \(url.path). Allow it in System Settings, Privacy & Security, Files and Folders." : "There is no file at \(url.path).\(Tools.near(url).map { " Did you mean “\($0)”?" } ?? "")")
            }
            lock.lock()
            let known = probed[url.path]
            lock.unlock()
            if let known, known.stamp == stamp { return known.item }
            if ["srt", "vtt"].contains(url.pathExtension.lowercased()) { throw CommandError("“\(url.lastPathComponent)” has captions in it. Put them on the timeline with add_captions: {\"captions\": \"\(url.path)\"}.") }
            var m = try MediaProbe.inspect(url)
            if m.name.isEmpty { m.name = url.lastPathComponent }
            m.path = url.path
            if m.bookmark == nil { m.bookmark = try? url.bookmarkData(options: .minimalBookmark) }
            lock.lock(); probed[url.path] = (stamp, m); lock.unlock()
            return m
        }
    }

    /// A file with almost the same name in the same folder.
    private static func near(_ url: URL) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path))?.filter { !$0.hasPrefix(".") } ?? []
        return Words.near(url.lastPathComponent, names)
    }

    /// Files in what was named: folders are opened with those in them, in the order Finder shows them, other files taken as they are.
    /// What isn't there is told when at least something is.
    static func files(_ paths: [String]) throws -> (files: [String], skipped: Int, missing: [String]) {
        try Files.patiently("the files") {
            var out: [String] = [], skipped = 0, missing: [String] = []
            for p in paths {
                let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL
                var folder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: u.path, isDirectory: &folder) else {
                    // "~/Movies/*.mov"
                    let star = u.lastPathComponent
                    if let to = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) { missing.append("“\(star)” is a link to \(to), and there is nothing."); continue }
                    guard star.contains("*"), let all = try? FileManager.default.contentsOfDirectory(atPath: u.deletingLastPathComponent().path) else { missing.append("There is no file or folder at \(u.path).\(near(u).map { " Did you mean “\($0)”?" } ?? "")"); continue }
                    let hits = all.filter { fnmatch(star, $0, FNM_CASEFOLD) == 0 && !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    if hits.isEmpty { missing.append("No file fits \(u.path).") }
                    out += hits.map { u.deletingLastPathComponent().appendingPathComponent($0).path }
                    continue
                }
                guard folder.boolValue, !["app", "photoslibrary", "fcpbundle"].contains(u.pathExtension.lowercased()) else { out.append(u.path); continue }
                let names = try FileManager.default.contentsOfDirectory(atPath: u.path).filter { !$0.hasPrefix(".") }, media = MediaProbe.expand([u]).map(\.path)
                // (A folder counts as one, and only when nothing in it can be used.)
                let used = Set(media.map { $0.dropFirst(u.path.count).drop { $0 == "/" }.prefix { $0 != "/" } })
                skipped += names.filter { !used.contains($0[...]) }.count
                out += media
                if media.isEmpty, paths.count == 1 { throw CommandError("There is nothing in \(u.path) that can be imported: \(names.isEmpty ? "it is empty" : "\(Read.count(names.count, "other file"))"). Videos, pictures and sound files work.") }
            }
            if out.isEmpty, let m = missing.first { throw CommandError(missing.count == 1 ? m : missing.prefix(8).joined(separator: "\n")) }
            return (out, skipped, missing)
        }
    }

    /// Runs work on several things at once and gives the results in their order.
    static func parallel<T, R>(_ list: [T], width: Int = 4, _ work: @escaping @Sendable (T) -> R) -> [R] {
        let boxes = list.map { _ in Late<R>() }, turns = DispatchSemaphore(value: width), all = DispatchGroup()
        for (i, x) in list.enumerated() {
            turns.wait()
            all.enter()
            let t = Thread {
                boxes[i].value = autoreleasepool { work(x) }
                turns.signal()
                all.leave()
            }
            t.stackSize = 4 << 20
            t.start()
        }
        all.wait()
        return boxes.compactMap(\.value)
    }
}

#if DEBUG
extension CommandEngine {
    /// Captions without speech recognition: these words are what every file says.
    public func pretend(_ words: [Captions.Word]) { tools.listen = { _, _, _ in Captions(words: words) } }
}
#endif
