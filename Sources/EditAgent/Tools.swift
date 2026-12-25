import CoreGraphics
import EditCore
import EditRender
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
        let pool = MediaPool(.stills), mixer = Mixer(), subjects = SubjectFinder()
        let s = Kit(pool: pool, mixer: mixer, subjects: subjects, engine: RenderEngine(media: pool, sound: mixer, subjects: subjects))
        // Longer than that no agent waits for an answer without a word.
        s.engine.patience = 15
        // (Otherwise it keeps the last finished picture of every clip: up to 1.5 GB.)
        s.engine.passes = true
        kept = s
        tidyLater()
        return s
    }
    var engine: RenderEngine { kit.engine }
    var mixer: Mixer { kit.mixer }
    var pool: MediaPool { kit.pool }
    var subjects: SubjectFinder { kit.subjects }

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

    /// A frame of a composition, no larger than `side` pixels on its long side. Problems and notes go by the id of a clip or effect.
    func frame(_ p: Project, _ comp: ID, at t: Double, side: Int, transparent: Bool = false) throws -> (image: CGImage, problems: [ID: String], notes: [ID: String]) {
        guard let c = p.comp(comp) else { throw CommandError("There is no composition “\(comp)”.") }
        let r = try engine.render(p, comp: comp, at: t, scale: min(1, Double(side) / Double(max(c.width, c.height))), transparent: transparent)
        guard let i = RenderEngine.image(r.texture) else { throw CommandError("The frame could not be read back.") }
        return (i, r.problems, r.notes)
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

    /// The picture as a file in memory. JPEG gets smaller until it fits `limit` bytes: models have small mouths.
    static func encode(_ i: CGImage, png: Bool = false, limit: Int = 900_000) throws -> Data {
        if png { return try data(i, .png, 1) }
        var out = Data()
        for q in [0.86, 0.75, 0.6, 0.45, 0.3] {
            out = try data(i, .jpeg, q)
            if out.count <= limit { return out }
        }
        return out
    }
    private static func data(_ i: CGImage, _ type: UTType, _ q: Double) throws -> Data {
        let d = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(d, type.identifier as CFString, 1, nil) else { throw CommandError("The picture could not be written.") }
        CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw CommandError("The picture could not be written.") }
        return d as Data
    }

    /// A finished picture as what the name of its file says: one that ends in .png is to be a PNG.
    static func recoded(_ d: Data, for name: String) -> Data {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension.lowercased()), [.png, .jpeg, .heic, .tiff].contains(type), let from = CGImageSourceCreateWithData(d as CFData, nil),
              CGImageSourceGetType(from) as String? != type.identifier, let i = CGImageSourceCreateImageAtIndex(from, 0, nil) else { return d }
        return (try? data(i, type, 0.92)) ?? d
    }

    /// What took long to find out about files, as they were then.
    struct Found: Codable {
        struct Seen: Codable { let stamp: ProjectStore.Stamp, footage: Analysis.Footage }
        struct Heard: Codable { let stamp: ProjectStore.Stamp, words: [Captions.Word] }
        var seen: [String: Seen] = [:], heard: [String: Heard] = [:]
    }
    private var known = Found()
    var found: Found { get { lock.withLock { known } } set { lock.withLock { known = newValue } } }

    /// What a file shows, and its best moments. That takes seconds, so the same file is only looked through once.
    func footage(of m: MediaItem, project: ID) throws -> Analysis.Footage {
        guard let url = Places.file(m, project: project), let stamp = ProjectStore.Stamp(url) else { return try Analysis.describe(m, project: project) }
        if let known = found.seen[url.path], known.stamp == stamp { return known.footage }
        let f = try Analysis.describe(m, project: project)
        lock.withLock { known.seen[url.path] = .init(stamp: stamp, footage: f) }
        return f
    }

    // MARK: Speech

    /// Writes down what is said in a file. Tests put in ears of their own.
    var listen: @Sendable (MediaItem, ID, String?) throws -> Captions = { try Analysis.transcribe($0, project: $1, language: $2) }

    /// The words in a file with their times. It takes a while, so the same file is only listened to once.
    func words(in m: MediaItem, project: ID, language: String?) throws -> [Captions.Word] {
        guard let url = Places.file(m, project: project), let stamp = ProjectStore.Stamp(url) else { throw CommandError("The file of \(m.label) is gone: \(m.path). Say where it is now with relink_media.") }
        let key = "\(url.path)|\(language ?? "")"
        if let known = found.heard[key], known.stamp == stamp { return known.words }
        let words = try listen(m, project, language).cues.flatMap(\.words)
        lock.withLock { known.heard[key] = .init(stamp: stamp, words: words) }
        return words
    }

    // MARK: Files

    /// A path without what is around it: quotation marks, blanks and line breaks. It may be an address (file:///Users/me/a%20trip.mp4) or written for a
    /// shell (/Users/me/a\ trip.mp4). What is there under just that name stays as it is.
    static func plain(_ path: String) -> String {
        func isThere(_ s: String) -> Bool { FileManager.default.fileExists(atPath: (s as NSString).expandingTildeInPath) }
        if isThere(path) { return path }
        let marks = CharacterSet(charactersIn: "\"'`“”„‘’«»")
        var s = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = s.unicodeScalars.first, marks.contains(a) || "/~".unicodeScalars.contains(a) { s = s.trimmingCharacters(in: marks.union(.whitespacesAndNewlines)) }
        if s.hasPrefix("file://") { s = URL(string: s)?.path ?? String(s.dropFirst(7)) }
        if s.contains("\\"), s.hasPrefix("/") || s.hasPrefix("~"), !isThere(s) { s = s.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression) }
        return s
    }

    /// "/Users/yourname/Movies/trip.mp4", as in examples: nobody here has that name, so it is in the folder of the one who is at this Mac.
    static func own(_ path: String) -> String {
        let s = (plain(path) as NSString).expandingTildeInPath, p = (s as NSString).pathComponents
        guard p.count > 3, ["Users", "home"].contains(p[1]), !FileManager.default.fileExists(atPath: "/\(p[1])/\(p[2])") else { return s }
        return p.dropFirst(3).reduce(NSHomeDirectory()) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// The same for a file that is to be read: only when it is there. It is called as on the disk, which doesn't tell large letters from small ones: “BEACH.MOV”
    /// is no other file than “beach.mov”.
    static func place(_ path: String) -> URL {
        let own = own(path), s = (plain(path) as NSString).expandingTildeInPath, u = URL(fileURLWithPath: own != s && FileManager.default.fileExists(atPath: own) ? own : s).standardizedFileURL
        guard let real = (try? u.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath else { return u }
        return [real, String(real.dropFirst(real.hasPrefix("/private/") ? 8 : 0))].first { $0 != u.path && $0.lowercased() == u.path.lowercased() }.map { URL(fileURLWithPath: $0) } ?? u
    }

    /// What a file is. The same file is only looked at once. Waits a limited time, because macOS may ask for permission.
    func probe(_ path: String) throws -> MediaItem {
        if let s = Missing.stands(path) { throw CommandError(s) }
        let url = Tools.place(path)
        return try Files.patiently("“\(url.lastPathComponent)”") { [self] in
            guard let stamp = ProjectStore.Stamp(url) else {
                throw CommandError(errno == EPERM || errno == EACCES ? "macOS doesn't allow reading \(url.path). Allow it in System Settings, Privacy & Security, Files and Folders." : "There is no file at \(url.path).\(Tools.near(url))")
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

    /// What to say about a file that isn't there: one with almost the same name, what there is instead, or that it can be made here.
    private static func near(_ url: URL) -> String {
        let p = url.pathComponents, files = FileManager.default
        // "/Users/me/…", as in examples.
        if p.count > 2, p[1] == "Users", !files.fileExists(atPath: "/Users/\(p[2])") { return " There is no “\(p[2])” on this Mac: files of its user are in \(NSHomeDirectory()). \(Missing.paths)" + made(url) }
        var folder = url.deletingLastPathComponent(), name = url.lastPathComponent
        while folder.path != "/", !files.fileExists(atPath: folder.path) { name = folder.lastPathComponent; folder.deleteLastPathComponent() }
        let isFile = folder.path == url.deletingLastPathComponent().path && !url.pathExtension.isEmpty
        let all = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).filter { MediaProbe.extensions.contains($0.pathExtension.lowercased()) || (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let names = all.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if let n = Words.near(name, names) {
            // In a folder with another name the file may well be there.
            let u = folder.appendingPathComponent(n), whole = p.dropFirst(folder.pathComponents.count + 1).reduce(u) { $0.appendingPathComponent($1) }
            return " Did you mean “\((files.fileExists(atPath: whole.path) ? whole : u).path)”?"
        }
        guard folder.path != "/" else { return made(url) }
        // Instead of a file there are other files, instead of a folder other folders. What else lies there is of no use to anybody.
        let some = names.filter { MediaProbe.extensions.contains(($0 as NSString).pathExtension.lowercased()) == isFile }
        if some.isEmpty { return (isFile ? " There is no video, picture or sound in \(folder.path)." : "") + made(url) }
        return " In \(folder.path) there \(some.count == 1 ? "is" : "are") \(some.prefix(12).joined(separator: ", "))\(some.count > 12 ? " and \(some.count - 12) more" : "")." + made(url)
    }

    /// Models make up files like "synthwave_background.mp4", "chrome_title.png" or "film_grain_overlay.mov". Some of that needs no file.
    private static func made(_ url: URL) -> String {
        let w = Op.words(url.deletingPathExtension().lastPathComponent)
        func without(_ x: Set<String>) -> [String]? { w.contains(where: x.contains) ? w.filter { !x.contains($0) } : nil }
        if let rest = without(["title", "titles", "text", "headline", "caption", "credits", "logo"]) {
            return " Words need no file: \(Show.call("add_title", ["texts": "Hello", "title": .str(rest.lazy.compactMap(Words.title).first?.name)]))."
        }
        if let rest = without(["overlay", "overlays", "effect", "effects", "fx", "texture"]), let d = Words.known(rest.joined(separator: " "), [.filter]) {
            return " That is an effect here: \(Show.call("add_effect", ["clip": "all", "effect": .string(d.id)]))."
        }
        return w.lazy.compactMap { Words.known($0, [.generator]) }.first.map { " A picture like that needs no file: \(Show.call("add_generator", ["generator": .string($0.id), "duration": 5]))." } ?? ""
    }

    /// Files in what was named: folders are opened with those in them, in the order Finder shows them, other files taken as they are.
    /// What isn't there is told when at least something is.
    static func files(_ paths: [String]) throws -> (files: [String], skipped: Int, missing: [String]) {
        try Files.patiently("the files") {
            var out: [String] = [], skipped = 0, missing: [String] = []
            lazy var others = Set(paths.map { place($0).path })
            for p in paths {
                if let s = Missing.stands(p) { missing.append(s); continue }
                let u = place(p)
                var folder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: u.path, isDirectory: &folder) else {
                    // "~/Movies/*.mov"
                    let star = u.lastPathComponent
                    // A slip in one of several long paths: the file lies beside the others.
                    if let v = others.map({ ($0 as NSString).deletingLastPathComponent + "/" + star }).sorted().first(where: { !others.contains($0) && FileManager.default.fileExists(atPath: $0, isDirectory: &folder) && !folder.boolValue }) {
                        out.append(v)
                        missing.append("There is nothing at \(u.path). “\(star)” lies beside the other files, so that one was taken: \(v)")
                        continue
                    }
                    if let to = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) { missing.append("“\(star)” is a link to \(to), and there is nothing."); continue }
                    guard star.contains("*"), let all = try? FileManager.default.contentsOfDirectory(atPath: u.deletingLastPathComponent().path) else { missing.append("There is no file or folder at \(u.path).\(near(u))"); continue }
                    let hits = all.filter { fnmatch(star, $0, FNM_CASEFOLD) == 0 && !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    if hits.isEmpty { missing.append("No file fits \(u.path).") }
                    out += hits.map { u.deletingLastPathComponent().appendingPathComponent($0).path }
                    continue
                }
                guard folder.boolValue, !["app", "photoslibrary", "fcpbundle"].contains(u.pathExtension.lowercased()) else { out.append(u.path); continue }
                // (Everything on the disk was read and put on the timeline.)
                if ["/", "/Users", "/Volumes", "/System", "/Library", "/Applications", NSHomeDirectory()].contains(u.path) { missing.append("“\(p)” is a folder with much more in it than the files for a video. Send the path of a file, or of the folder that they are in."); continue }
                let names = try FileManager.default.contentsOfDirectory(atPath: u.path).filter { !$0.hasPrefix(".") }, media = MediaProbe.expand([u]).map(\.path)
                // (A folder counts as one, and only when nothing in it can be used.)
                let used = Set(media.map { $0.dropFirst(u.path.count).drop { $0 == "/" }.prefix { $0 != "/" } })
                skipped += names.filter { !used.contains($0[...]) }.count
                out += media
                // (With others beside it only a note.)
                if media.isEmpty { missing.append("There is nothing in \(u.path) that can be imported: \(names.isEmpty ? "it is empty" : "\(Read.count(names.count, "other file"))"). Videos, pictures and sound files work.") }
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
