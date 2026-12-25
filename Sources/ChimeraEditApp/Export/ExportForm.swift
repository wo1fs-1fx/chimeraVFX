import Accelerate
import AppKit
import EditCore
import EditEffects
import EditRender
import Foundation
import Observation

/// The ways to export, in people's words.
enum ExportKind: String, CaseIterable, Codable, Identifiable {
    case share, small, master, transparent, gif, frames, sound
    var id: String { rawValue }

    var name: String {
        switch self {
        case .share: return "For Sharing"
        case .small: return "Smaller File"
        case .master: return "Editing Master"
        case .transparent: return "With Transparency"
        case .gif: return "Animated GIF"
        case .frames: return "Picture Sequence"
        case .sound: return "Sound Only"
        }
    }
    var about: String {
        switch self {
        case .share: return "Plays everywhere"
        case .small: return "Same quality, for newer devices"
        case .master: return "Large, for editing further"
        case .transparent: return "To lay over other videos"
        case .gif: return "A short loop without sound"
        case .frames: return "A folder with every frame"
        case .sound: return "Music, voice and effects"
        }
    }
    var codec: String {
        switch self {
        case .share: return "H.264"
        case .small: return "HEVC"
        case .master: return "ProRes 422"
        case .transparent: return "ProRes 4444"
        case .gif: return "GIF"
        case .frames: return "PNG"
        case .sound: return "M4A, WAV"
        }
    }
    var symbol: String {
        switch self {
        case .share: return "paperplane"
        case .small: return "arrow.down.right.and.arrow.up.left"
        case .master: return "film"
        case .transparent: return "checkerboard.rectangle"
        case .gif: return "repeat"
        case .frames: return "square.stack"
        case .sound: return "waveform"
        }
    }

    /// Names for how good it gets; empty where there is nothing to choose.
    var qualities: [(ExportSettings.Quality, String)] {
        switch self {
        case .share, .small, .gif: return [(.small, "Low"), (.good, "Good"), (.high, "High"), (.best, "Best")]
        case .master: return [(.small, "Proxy"), (.good, "LT"), (.high, "422"), (.best, "HQ")]
        case .frames: return [(.high, "8 bit"), (.best, "16 bit")]
        case .transparent, .sound: return []
        }
    }
    /// Sizes to choose from, by the shorter side; for GIFs by the longer one.
    var sizes: [Int] { self == .gif ? [1080, 800, 640, 480, 320] : [2160, 1440, 1080, 720, 480] }
}

/// What is set for one kind of export. Remembered for the next time.
struct ExportChoices: Codable, Hashable {
    enum Size: Codable, Hashable { case project, side(Int), custom(Int, Int) }
    var size = Size.project
    var fps: Double?
    var quality = ExportSettings.Quality.high
    var audio = true
    var transparent = true
    var wav = false
}

/// The export sheet's state: what is chosen, what it comes to, and where it goes.
@MainActor @Observable
final class ExportForm {
    private(set) var project: Project
    private(set) var comp: Comp
    private let queue: ExportQueue
    var kind: ExportKind { didSet { Saved.set("exportKind", kind.rawValue); name = suggestion(name, from: oldValue); work() } }
    private(set) var all: [ExportKind: ExportChoices]
    var choices: ExportChoices { get { all[kind] ?? ExportForm.usual(kind) } set { all[kind] = newValue; remember(); work() } }
    /// The part to export; nil is everything.
    var range: ClosedRange<Double>? { didSet { work() } }
    var name: String { didSet { check() } }
    private(set) var folder: URL { didSet { check() } }
    /// Chosen in the panel that asks before it replaces something.
    private var replace: URL?

    // What it comes to.
    private(set) var plan: ExportPlan?
    private(set) var bytes = 0
    /// Why it can't be exported like this.
    private(set) var trouble: String?
    /// Nothing can be written into the folder.
    private(set) var locked = false
    /// What one should know before.
    private(set) var hints: [Hint] = []
    struct Hint: Hashable {
        let text: String
        /// Something may be wrong, not just different.
        var warns = false
        /// Where the part has to end to put it right.
        var end: Double?
        /// The clip it is about.
        var clip: Place?
        /// It is about a nested clip that is open: there is more around it.
        var inside = false
        struct Place: Hashable { let comp: ID, id: ID, time: Double }
    }
    /// The file that is already there under this name.
    private(set) var taken: String?
    private let missing: [MediaItem]
    /// There is something to hear on the timeline.
    let audible: Bool
    var ending: String { settings.format == .png ? "" : ".\(Exporter.ending(settings.format))" }

    init(_ p: Project, _ c: Comp, _ q: ExportQueue) {
        project = p
        comp = c
        queue = q
        let k = ExportKind(rawValue: Saved.text("exportKind", "share")) ?? .share
        kind = k
        all = (try? JSONDecoder().decode([ExportKind: ExportChoices].self, from: Data(Saved.text("exportChoices", "").utf8))) ?? [:]
        let half = c.frame / 2
        if c.rangeIn != nil || c.rangeOut != nil {
            let a = c.rangeIn ?? 0, b = min(c.duration, c.rangeOut ?? c.duration)
            if b - a > half { range = a...b }
        }
        let home = Saved.testing ? Places.home.appendingPathComponent("Exports", isDirectory: true) : (FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser)
        let last = Saved.text("exportFolder", "")
        folder = !last.isEmpty && FileManager.default.fileExists(atPath: last) ? URL(fileURLWithPath: last, isDirectory: true) : home
        name = ""
        missing = ExportForm.missing(p, c)
        audible = (try? ExportPlan(p, comp: c.id, ExportSettings()))?.audio ?? false
        name = suggestion("", from: k)
        work()
    }

    /// The timeline was put right from here.
    func changed(_ p: Project, _ c: Comp) {
        project = p
        comp = c
        if let r = range, r.upperBound > c.duration { range = r.lowerBound < c.duration - c.frame ? r.lowerBound...c.duration : nil }
        work()
    }

    private static func usual(_ k: ExportKind) -> ExportChoices { var c = ExportChoices(); if k == .gif { c.size = .side(640); c.transparent = false }; if k == .frames { c.transparent = false }; return c }

    private func remember() { if let d = try? JSONEncoder().encode(all) { Saved.set("exportChoices", String(decoding: d, as: UTF8.self)) } }

    // MARK: Settings

    var settings: ExportSettings {
        var s = ExportSettings(), c = choices
        switch kind {
        case .share: s.format = .h264
        case .small: s.format = .hevc
        case .master: s.format = .prores422
        case .transparent: s.format = .prores4444
        case .gif: s.format = .gif
        case .frames: s.format = .png
        case .sound: s.format = c.wav ? .wav : .m4a
        }
        if !kind.qualities.isEmpty, !kind.qualities.contains(where: { $0.0 == c.quality }) { c.quality = .high }
        s.quality = c.quality
        (s.width, s.height) = size(c.size).map { ($0.0, $0.1) } ?? (nil, nil)
        s.fps = c.fps
        s.audio = c.audio
        s.transparent = c.transparent && s.format.canBeTransparent
        s.from = range?.lowerBound ?? 0
        s.to = range?.upperBound ?? comp.duration
        return s
    }

    /// The frame for a choice of size, in the proportions of the project. nil leaves it as it is.
    func size(_ s: ExportChoices.Size) -> (Int, Int)? {
        let w = Double(comp.width), h = Double(comp.height)
        switch s {
        case .project: return kind == .gif ? (comp.width, comp.height) : nil
        case .custom(let a, let b): return (a, b)
        case .side(let n):
            let k = Double(n) / (kind == .gif ? max(w, h) : min(w, h))
            // Encoders want even numbers.
            func side(_ x: Double) -> Int { max(2, Int((x * k / 2).rounded()) * 2) }
            return (side(w), side(h))
        }
    }

    func sizeName(_ s: ExportChoices.Size) -> String {
        guard let (w, h) = size(s) else { return "Like the project (\(comp.width) × \(comp.height))" }
        switch s {
        case .project: return "Like the project (\(comp.width) × \(comp.height))"
        case .custom: return "\(w) × \(h)"
        case .side(let n): return "\(kind == .gif ? "\(n) wide" : (n == 2160 ? "4K" : "\(n)p")) (\(w) × \(h))".replacingOccurrences(of: "wide", with: comp.height > comp.width ? "high" : "wide")
        }
    }

    // MARK: What it comes to

    private func work() {
        let s = settings
        trouble = nil
        hints = []
        do {
            let p = try ExportPlan(project, comp: comp.id, s)
            plan = p
            bytes = Exporter.estimate(project, comp: comp.id, s)
            hints = p.notes.map { Hint(text: $0) }
            // (Of a project without any picture that isn't news.)
            if p.empty > 0, p.empty < p.seconds - comp.frame / 2 {
                let plain = max(comp.background.r, comp.background.g, comp.background.b) < 0.02 ? "black" : "the plain background"
                hints.insert(Hint(text: "The last \(shortText(p.empty)) are \(p.audio ? "only sound over \(plain)" : plain).", warns: true, end: p.start + p.seconds - p.empty), at: 0)
            }
            if s.format == .gif, p.seconds > 15 { hints.append(Hint(text: "GIFs of more than 15 seconds get very large, and many apps won’t play them.", warns: true)) }
            if !s.format.hasPicture, !audible { trouble = "There is nothing to hear on the timeline." }
        } catch { plan = nil; bytes = 0; trouble = error.localizedDescription }
        if s.format.hasPicture, let f = ExportForm.samples(project, comp, range), let first = f.texts.first {
            let more = f.texts.count - 1, words = "“\(first.count > 40 ? first.prefix(38) + "…" : first)”"
            hints.insert(Hint(text: more == 0 ? "\(words) is still the sample text of a title." : "\(words) and \(more) more \(more == 1 ? "line" : "lines") are still sample text.", warns: true, clip: f.first), at: 0)
        }
        // Of files that are gone the renderer draws stripes.
        let gone = missing.filter { $0.kind != .audio || s.format.hasSound }
        if let m = gone.first {
            let who = "“\(m.name)”" + (gone.count == 1 ? "" : (gone.count == 2 ? " and “\(gone[1].name)”" : " and \(gone.count - 1) more files")), one = gone.count == 1
            let then = !s.format.hasPicture || gone.allSatisfy { $0.kind == .audio } ? "won’t be heard" : "will show as stripes"
            hints.insert(Hint(text: "\(who) can’t be found and \(then). Find \(one ? "it" : "them") in the library first.", warns: true), at: 0)
        }
        // Whoever went in to put something right may take this for the whole video.
        if comp.id != project.main { hints.insert(Hint(text: "This is only the nested clip “\(comp.name)”.", inside: true), at: 0) }
        check()
    }

    /// Files used here that are gone.
    private static func missing(_ p: Project, _ c: Comp) -> [MediaItem] {
        var used: Set<ID> = [], seen: Set<ID> = []
        func walk(_ c: Comp) {
            guard seen.insert(c.id).inserted else { return }
            for k in c.clips where k.enabled { if let m = k.media { used.insert(m) }; if k.kind == .comp, let inner = p.comp(k.comp) { walk(inner) } }
        }
        walk(c)
        return p.media.filter { used.contains($0.id) && Places.file($0, project: p.id) == nil }
    }

    /// Words of ready-made titles that nobody has replaced: the small line below the one that was typed is easily overlooked.
    static func samples(_ p: Project, _ c: Comp, _ part: ClosedRange<Double>?) -> (texts: [String], first: Hint.Place)? {
        var texts: [String] = [], first: Hint.Place?, seen: Set<ID> = []
        func walk(_ c: Comp, _ part: ClosedRange<Double>?) {
            guard seen.insert(c.id).inserted else { return }
            let solo = c.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
            for k in c.clips.sorted(by: { ($0.start, $1.lane) < ($1.start, $0.lane) }) where k.enabled && !c.lane(k.lane).hidden && (!solo || k.solo) && part.map({ k.start < $0.upperBound && k.end > $0.lowerBound }) ?? true {
                if k.kind == .comp, let inner = p.comp(k.comp) { walk(inner, nil) }
                guard k.kind == .text, case let says = k.prop("text").value.text, sampleTexts.contains(bare(sample: says)) else { continue }
                texts.append(says.split(whereSeparator: \.isNewline).first.map(String.init) ?? says)
                first = first ?? Hint.Place(comp: c.id, id: k.id, time: c.snapToFrame(k.showing))
            }
        }
        walk(c, part)
        return first.map { (texts, $0) }
    }

    /// (Some do as they are.)
    private static let sampleTexts: Set<String> = Set(PresetRegistry.shared.titles.flatMap(\.fields).map { bare(sample: $0.example) })
        .subtracting(["3", "01", "go!", "live", "follow", "following", "directed by", "thanks for watching", "wait for it", "press start"])
    private static func bare(sample s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0.isPunctuation || $0 == " " } }

    // MARK: Where it goes

    /// Without the ending somebody typed as well: the format decides it.
    private static func bare(_ name: String) -> String { let n = name as NSString; return Exporter.endings.contains(n.pathExtension.lowercased()) ? n.deletingPathExtension : name }

    private var clean: String {
        var n = ExportForm.bare(name.trimmingCharacters(in: .whitespacesAndNewlines))
        for bad in ["/", ":", "\\"] { n = n.replacingOccurrences(of: bad, with: "-") }
        // What begins with a dot is hidden in the Finder, and more than 255 bytes don't fit into a name (accents are counted by themselves).
        n = String(n.drop { $0 == "." }.prefix(240))
        while n.decomposedStringWithCanonicalMapping.utf8.count > 240 { n.removeLast() }
        return n
    }

    var file: URL { folder.appendingPathComponent(clean + ending) }

    /// A name to begin with; one that was typed stays.
    private func suggestion(_ now: String, from old: ExportKind) -> String {
        func usual(_ f: ExportSettings.Format) -> String { var s = ExportSettings(); s.format = f; let n = Exporter.fileName(project, comp: comp.id, s); return f == .png ? n : (n as NSString).deletingPathExtension }
        return now.isEmpty || now == usual(old == .frames ? .png : .h264) ? usual(kind == .frames ? .png : .h264) : now
    }

    private func check() {
        taken = nil
        locked = FileManager.default.fileExists(atPath: folder.path) && !FileManager.default.isWritableFile(atPath: folder.path)
        guard !clean.isEmpty else { return }
        let f = file, free = Exporter.freeName(f)
        if f != replace, f != free { taken = free.lastPathComponent }
    }

    var canExport: Bool { trouble == nil && !locked && plan != nil && !clean.isEmpty }

    /// Asks for a place. The panel also asks before something is replaced.
    func choose(over window: NSWindow?) {
        guard !Saved.testing else { return }
        let p = NSSavePanel()
        p.directoryURL = folder
        p.nameFieldStringValue = clean + ending
        p.canCreateDirectories = true
        p.isExtensionHidden = false
        p.prompt = "Choose"
        p.message = kind == .frames ? "The frames go into a folder of this name." : ""
        let done = { (r: NSApplication.ModalResponse) in
            guard r == .OK, let u = p.url else { return }
            self.folder = u.deletingLastPathComponent()
            self.name = ExportForm.bare(u.lastPathComponent)
            // The panel has asked about this one, and no other.
            self.replace = self.file.path == u.path ? self.file : nil
            self.check()
            Saved.set("exportFolder", self.folder.path)
        }
        if let window { p.beginSheetModal(for: window, completionHandler: done) } else { done(p.runModal()) }
    }

    /// Hands the export to the queue.
    func start(_ m: AppModel) {
        guard canExport else { return }
        queue.add(project, comp: comp.id, settings, to: file == replace ? file : Exporter.freeName(file))
        m.panels.showExport = false
        m.panels.over = .exports
    }
}

/// The frame shown in the sheet, drawn away from the main thread by an engine of its own. Only the newest wish counts.
@MainActor @Observable
final class ExportPreview {
    private(set) var image: CGImage?
    @ObservationIgnored private let painter = Painter()
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var next: (t: Double, clear: Bool)?

    private final class Painter: @unchecked Sendable {
        let queue = DispatchQueue(label: "chimeraedit.export.preview", qos: .userInitiated)
        lazy var engine = RenderEngine(media: MediaPool(.stills), sound: Mixer(), subjects: SubjectFinder())
    }

    func show(_ p: Project, _ c: Comp, at t: Double, transparent: Bool) {
        guard !busy else { next = (t, transparent); return }
        busy = true
        let painter = painter, scale = min(1, 900 / Double(max(1, c.width, c.height)))
        painter.queue.async {
            let i = try? painter.engine.image(p, comp: c.id, at: t, scale: scale, transparent: transparent).image
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.busy = false
                if let i { self.image = i }
                if let n = self.next { self.next = nil; self.show(p, c, at: n.t, transparent: n.clear) }
            } }
        }
    }
}

/// How loud the finished sound is along the timeline, worked out away from the main thread from left to right.
@MainActor @Observable
final class SoundPreview {
    static let count = 116
    private(set) var bars: [Float] = []
    @ObservationIgnored private var job: Task<Void, Never>?

    func show(_ p: Project, _ c: Comp) {
        guard bars.isEmpty, job == nil else { return }
        let n = SoundPreview.count
        job = Task.detached(priority: .userInitiated) { [weak self] in
            let mixer = Mixer()
            var out: [Float] = []
            for i in 0..<n {
                if Task.isCancelled { return }
                out.append(SoundPreview.level(mixer, p, c, i, of: n))
                if i % 6 == 5 || i == n - 1 { await self?.take(out) }
            }
        }
    }

    /// How high bar i of n is, 0 to 1. Of a long composition a short piece for each bar has to do.
    nonisolated static func level(_ mixer: Mixer, _ p: Project, _ c: Comp, _ i: Int, of n: Int) -> Float {
        let step = c.duration / Double(n), s = mixer.mix(p, comp: c.id, from: Double(i) * step, count: Int(min(step, 0.25) * Mixer.rate))
        return s.isEmpty ? 0 : min(1, pow(vDSP.rootMeanSquare(s) * 1.6, 0.7))
    }

    private func take(_ b: [Float]) { bars = b }
    func stop() { job?.cancel(); job = nil }
}

/// "2.6 s", and from a minute on "1:20".
func shortText(_ s: Double) -> String { s < 60 ? String(format: "%.1f s", s) : lengthText(s) }
