import CoreGraphics
import EditCore
import Foundation

public struct ExportSettings: Sendable, Codable, Hashable {
    public enum Format: String, Sendable, Codable, CaseIterable {
        /// Plays everywhere.
        case h264
        /// Smaller at the same quality.
        case hevc
        /// Large files for further editing.
        case prores422
        /// The same, with transparency.
        case prores4444
        case gif
        /// One PNG for each frame, in a folder.
        case png
        /// Sound only.
        case m4a, wav

        public var hasPicture: Bool { self != .m4a && self != .wav }
        public var hasSound: Bool { self != .gif && self != .png }
        public var canBeTransparent: Bool { self == .prores4444 || self == .gif || self == .png }
    }
    public enum Quality: String, Sendable, Codable, CaseIterable {
        case small, good, high, best
        /// One of four values, by quality.
        func pick<T>(_ small: T, _ good: T, _ high: T, _ best: T) -> T {
            switch self { case .small: return small; case .good: return good; case .high: return high; case .best: return best }
        }
    }

    public var format = Format.h264
    public var quality = Quality.high
    /// nil keeps the composition's. With only one of the two the other follows from the shape of the frame.
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    /// Seconds in the composition; nil uses its range, or all of it.
    public var from: Double?
    public var to: Double?
    public var audio = true
    /// Leaves out the background (ProRes 4444, PNG, GIF).
    public var transparent = false
    /// Bytes the file may have at most (H.264 and HEVC). It gets fewer bits for that, and a smaller picture when they would be too few for this one.
    public var most: Int?
    public init() {}
}

/// Writes a composition to a file.
public final class Exporter: @unchecked Sendable {
    public struct Result: Sendable {
        /// Where it is: the ending is corrected when it didn't fit the format.
        public let url: URL
        public let bytes: Int
        /// How long the video or sound is.
        public let seconds: Double
        /// Clips and effects that could not be drawn as they should.
        public let problems: [ID: String]
        /// Where the file differs from what was asked for, in words.
        public let notes: [String]
        /// Seconds it took to write.
        public let took: Double
        public init(url: URL, bytes: Int, seconds: Double, problems: [ID: String], notes: [String] = [], took: Double = 0) {
            self.url = url; self.bytes = bytes; self.seconds = seconds; self.problems = problems; self.notes = notes; self.took = took
        }
    }

    /// The file name ending for a format. (PNG frames go into a folder; a name that ends in .png becomes the folder's name.)
    public static func ending(_ f: ExportSettings.Format) -> String {
        switch f {
        case .h264, .hevc: return "mp4"
        case .prores422, .prores4444: return "mov"
        case .gif, .png, .m4a, .wav: return f.rawValue
        }
    }

    /// Endings that say what a file is. One that doesn't fit is replaced; anything else after a dot belongs to the name (“v1.2”).
    public static let endings = MediaProbe.convertible.union(["mp4", "m4v", "mov", "avi", "mpg", "mpeg", "mts", "3gp", "gif", "png", "m4a", "mp3", "aac", "wav", "wave", "aif", "aiff", "flac", "ogg", "opus"])

    /// The name to suggest for a file: the project's, and the composition's when it isn't the main one.
    public static func fileName(_ project: Project, comp: ID? = nil, _ settings: ExportSettings) -> String {
        var name = project.name
        if let c = project.comp(comp), c.id != project.main { name += " - \(c.name)" }
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        name = name.components(separatedBy: bad).filter { !$0.isEmpty }.joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        while name.utf8.count > 200 { name.removeLast() }
        if name.isEmpty { name = "Untitled" }
        return settings.format == .png ? "\(name) frames" : "\(name).\(ending(settings.format))"
    }

    /// About how large the file gets. 0 when there is nothing to export.
    public static func estimate(_ project: Project, comp: ID? = nil, _ settings: ExportSettings) -> Int {
        (try? ExportPlan(project, comp: comp, settings))?.bytes ?? 0
    }

    /// Runs on the calling thread. `progress` gets 0…1 and returns false to stop (a half-written file is removed).
    /// Give it a media source of its own, so it doesn't fight the viewer over the decoders.
    /// - Parameter over: whether it may replace a file. Without it, only one that is there when it begins; what comes in the meantime stays.
    public static func export(_ project: Project, comp: ID? = nil, to url: URL, _ settings: ExportSettings, media: MediaSource, sound: SoundMixing & SoundSource, subjects: SubjectSource?, over: Bool? = nil,
                              progress: (Double) -> Bool = { _ in true }) throws -> Result {
        var plan = try ExportPlan(project, comp: comp, settings)
        let began = Date()
        var target = try ExportTarget(url, name: fileName(project, comp: comp, settings), plan.format, bytes: plan.bytes)
        let lost = Replaced(target.final), wanted = target.final, over = over ?? FileManager.default.fileExists(atPath: wanted.path)
        if let used = project.media.first(where: { lost.contains($0, of: project.id) }) {
            target.discard()
            throw CommandError("\(target.final.path) is a file this project uses (“\(used.name)”). Exporting there would destroy it: choose another name.")
        }
        // Keeps the Mac awake and the app at full speed until the file is done.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Exporting “\(project.name)”")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        do {
            guard progress(0) else { throw stopped }
            let engine = RenderEngine(media: media, sound: sound, subjects: subjects)
            engine.patience = .infinity
            engine.passes = true
            let stop = plan.frames > 0 ? ChimeraFX.workAhead(project, plan.comp.id, from: plan.start) : {}
            defer { stop() }
            // The last bit is for closing the file.
            func tick(_ x: Double) throws { guard progress(min(x, 0.99)) else { throw stopped } }
            try Steadying.shared.finish(project, plan.comp.id) { try tick(0) }
            var broken = 0
            func rest() throws { for _ in 0..<10 { try tick(0); Thread.sleep(forTimeInterval: 0.1) } }
            // Frames that need the one before them can't be drawn again alone, so after a loss the whole file is. (Movies go back to that frame.)
            func write() throws -> [ID: String] {
                try EncoderTrouble.again(&broken, rest) { safe in
                    try LostFrame.again {
                        target.begin()
                        engine.forget()
                        let frames = FrameMaker(project, plan, engine)
                        switch plan.format {
                        case .gif: try GIFExport.run(frames, to: target.temp, tick)
                        case .png: try PNGExport.run(frames, to: target.temp, name: target.final.lastPathComponent, tick)
                        default: try MovieExport.run(frames, to: target.temp, target.type, sound: sound, safe: safe, tick)
                        }
                        return frames.problems
                    }
                }
            }
            var problems = try write()
            // Encoders don't promise the rate they are given, and can't keep to it at all when a picture is nothing but noise. A file that got
            // too large is written again with less room, and so with a smaller picture at some point.
            var share = 1.0
            while let most = settings.most, plan.room != nil, target.written > most {
                share *= Double(most) / Double(target.written) * 0.94
                plan = try ExportPlan(project, comp: comp, settings, share: share)
                problems = try write()
            }
            try target.finish(over: over)
            _ = progress(1)
            let notes = plan.notes + (target.final == wanted ? [] : [taken(wanted, target.final)]) + (broken > 1 && plan.frames > 0 ? ["This Mac's video hardware gave up twice, so the file was made without it. That is slower, and the picture is just as good."] : [])
            return Result(url: target.final, bytes: target.bytes, seconds: plan.seconds, problems: problems, notes: notes, took: Date().timeIntervalSince(began))
        } catch {
            target.discard()
            throw ExportTarget.explain(error, target.final)
        }
    }

    /// What to say when a file got another name than was told before.
    public static func taken(_ wanted: URL, _ now: URL) -> String { "There already was a “\(wanted.lastPathComponent)” when it was done, so this one is “\(now.lastPathComponent)”." }

    static let stopped = CommandError("The export was stopped.")
}

/// What an export comes to, worked out from its settings.
public struct ExportPlan: Sendable {
    public let format: ExportSettings.Format
    public let quality: ExportSettings.Quality
    public let comp: Comp
    public let width: Int
    public let height: Int
    public let rate: FrameRate
    /// Pictures in the file; 0 for sound alone.
    public let frames: Int
    /// Where it starts in the composition.
    public let start: Double
    public let seconds: Double
    public let transparent: Bool
    /// There is sound to put in it.
    public let audio: Bool
    /// Seconds at the end in which there is nothing to see any more: music that goes on, usually.
    public let empty: Double
    /// Where the result differs from what was asked for, in words.
    public let notes: [String]

    /// Pixels drawn for each composition pixel, and where that picture lies in the frame.
    let scale: Double
    let x: Int
    let y: Int
    /// The picture misses the frame by a pixel or two (odd sizes): its edge is repeated, so no line shows.
    let snug: Bool
    /// Bits a second there is room for, when the file has to stay small.
    let room: Double?
    let soundRate: Int
    private let first: Int

    /// - Parameter share: how much of the room in a file of limited size it may plan with.
    public init(_ project: Project, comp id: ID? = nil, _ s: ExportSettings, share: Double = 1) throws {
        guard let c = project.comp(id ?? project.main) else {
            throw CommandError("There is no composition “\(id ?? "")”. This project has: \(project.comps.map(\.id).joined(separator: ", ")).")
        }
        comp = c; format = s.format; quality = s.quality
        var said: [String] = []

        // Which part
        let length = c.duration, half = c.frame / 2
        guard length > half else { throw CommandError("“\(c.name)” is empty, so there is nothing to export. Add a clip first.") }
        let from = max(0, s.from ?? c.rangeIn ?? 0), wanted = s.to ?? c.rangeOut ?? length
        guard from.isFinite, wanted.isFinite, min(wanted, length) - from > half else {
            throw CommandError("The part to export is empty: it goes from \(from.short) to \(wanted.short) seconds, and “\(c.name)” is \(length.short) seconds long.")
        }
        if let t = s.to, t > length + half { said.append("“\(c.name)” ends at \(length.short) seconds, so the export does too.") }
        let to = min(wanted, length)

        // How many pictures a second
        var fps = s.fps ?? (s.format == .gif ? ExportPlan.gifRate(c.rate) : c.rate.value)
        guard fps.isFinite, fps > 0 else { throw CommandError("The frame rate has to be more than 0.") }
        if s.format == .gif, fps > 50 { fps = 50; said.append("GIFs play at 50 frames a second at most.") }
        if fps > 240 { said.append("The frame rate is 240, the highest there is.") }
        rate = FrameRate(fps)

        if s.format.hasPicture {
            first = c.rate.nearestFrame(from)
            start = c.rate.time(ofFrame: first)
            frames = max(1, Int(((to - start) * rate.value).rounded()))
            seconds = rate.time(ofFrame: frames)
        } else {
            first = 0; start = from; frames = 0; seconds = to - from
        }

        audio = s.format.hasSound && (s.audio || !s.format.hasPicture) && (!s.format.hasPicture || project.isHeard(c))

        // What a limit for the file leaves for sound and pictures
        var bits = ExportPlan.soundRate, left: Double?
        if let most = s.most, [.h264, .hevc].contains(s.format) {
            let all = Double(most) * share * 8 * 0.95 / seconds
            if audio { bits = [192_000, 128_000, 96_000].first { Double($0) < all * 0.12 } ?? 64_000 }
            left = all - (audio ? Double(bits) : 0)
            guard left ?? 0 > 60_000 else { throw CommandError("\(seconds.short) seconds don't fit into a file of \(ByteCountFormatter.string(fromByteCount: Int64(most), countStyle: .file)). Allow a larger one, or export a shorter part.") }
        }
        soundRate = bits; room = left

        // How large
        let even = [.h264, .hevc, .prores422].contains(s.format)
        func given(_ v: Int?) -> Double? { v.flatMap { $0 > 0 ? Double(even ? max(2, $0 / 2 * 2) : $0) : nil } }
        var w = given(s.width), h = given(s.height)
        let cw = Double(max(1, c.width)), ch = Double(max(1, c.height))
        if s.format == .gif, w == nil, h == nil { if cw >= ch { w = min(640, cw) } else { h = min(640, ch) } }
        if let room {
            // Few pixels that are clean look better than many that are not.
            let fit = min(w.map { $0 / cw } ?? .infinity, h.map { $0 / ch } ?? .infinity), f = fit.isFinite ? fit : 1
            let k = sqrt(pow(room / ExportPlan.rate(s.format == .h264 ? 4.5 : 2.8, pixels: cw * ch * f * f, fps: rate.value), 1.25))
            if k < 1 {
                // Without a frame of its own the picture keeps its shape exactly: 16:9 goes in steps of 32 × 18.
                let own = w == nil || h == nil, exact = stride(from: 2.0, through: 64, by: 2).first { ($0 * ch / cw).remainder(dividingBy: 2) == 0 }, step = own ? exact ?? 8 : 8
                func less(_ v: Double) -> Double { max(64, (v * k / step).rounded(.down) * step) }
                if own { w = less(cw * f); h = nil } else { w = w.map(less); h = h.map(less) }
            }
        }
        let fit = min(w.map { $0 / cw } ?? .infinity, h.map { $0 / ch } ?? .infinity)
        scale = fit.isFinite ? fit : 1
        let pw = max(1, Int((cw * scale).rounded())), ph = max(1, Int((ch * scale).rounded()))
        width = w.map { Int($0) } ?? (even ? (pw + 1) / 2 * 2 : pw)
        height = h.map { Int($0) } ?? (even ? (ph + 1) / 2 * 2 : ph)
        snug = width - pw <= 2 && height - ph <= 2
        x = (width - pw) / 2; y = (height - ph) / 2
        let asked = (s.width ?? (s.height == nil ? c.width : width), s.height ?? (s.width == nil ? c.height : height))
        if room != nil, width < asked.0 - 1 || height < asked.1 - 1 { said.append("The picture is \(width) × \(height), so that the file stays small enough.") }
        else if s.format.hasPicture, even, asked != (width, height) { said.append("The size is \(width) × \(height) instead of \(asked.0) × \(asked.1): this format needs even numbers.") }
        if s.format.hasPicture {
            let long = max(width, height), short = min(width, height)
            let most = s.format == .png ? (16384, 16384) : (s.format == .gif ? (4096, 4096) : (8192, 4320))
            guard long <= most.0, short <= most.1 else { throw CommandError("\(width) × \(height) is too large for this format: \(most.0) × \(most.1) is the most. Set a smaller width or height.") }
            if s.format == .h264, long > 4096 || short > 2304 { said.append("H.264 larger than 4096 × 2304 takes very long to make, and many players can't show it. HEVC is made for this size.") }
        }

        transparent = s.transparent && s.format.canBeTransparent
        if s.transparent, s.format.hasPicture, !transparent { said.append("This format has no transparency, so the background is in the picture. Use prores4444, png or gif for a see-through one.") }
        let rest = to - max(start, Timeline.pictureEnd(c))
        empty = s.format.hasPicture && rest > c.frame * 1.5 ? rest : 0
        notes = said
    }

    /// The moment of the composition a frame of the file shows.
    func time(_ n: Int) -> Double { rate == comp.rate ? rate.time(ofFrame: first + n) : start + rate.time(ofFrame: n) }
    /// Whole frame rates count time in thousandths of a frame, as players expect; 1/24 alone would be a very coarse clock.
    var ticks: Int { rate.num < 1000 ? 1000 : 1 }
    /// Pairs of samples, exactly as long as the pictures.
    var samples: Int { Int((seconds * Mixer.rate).rounded()) }

    /// Whole steps of the composition's own frames look smoother than a rate that skips unevenly.
    private static func gifRate(_ r: FrameRate) -> Double {
        if r.value <= 20 { return r.value }
        let even = r.value / (r.value / 20).rounded(.up)
        return even >= 14 ? even : 15
    }

    // MARK: How large the file gets

    static let soundRate = 256_000

    /// Bits a second that keep the quality of so many megabits for 1080p at 30 frames: four times the pixels need about three times the
    /// bits, twice the frames half as many again.
    private static func rate(_ mega: Double, pixels: Double, fps: Double) -> Double { mega * 1_000_000 * pow(pixels / 2_073_600, 0.8) * pow(fps / 30, 0.6) }

    /// Bits a second for the pictures.
    var bitRate: Int {
        let pixels = Double(width * height), perSecond = pixels * rate.value
        switch format {
        case .prores4444: return Int(perSecond * (transparent ? 6.2 : 5.3))
        // Apple's figures for Proxy, LT, 422 and HQ.
        case .prores422: return Int(perSecond * quality.pick(0.73, 1.65, 2.37, 3.55))
        case .h264, .hevc:
            let mega = format == .h264 ? quality.pick(4, 9, 16, 36) : quality.pick(2.5, 5.5, 10, 24)
            return Int(min(max(800_000, ExportPlan.rate(mega, pixels: pixels, fps: rate.value)), room ?? .infinity))
        default: return 0
        }
    }

    var bytes: Int {
        // Where there is only the background, pictures take next to nothing.
        let filled = seconds - empty, pixels = Double(width * height) * rate.value * filled
        switch format {
        // Between flat graphics (a fifth of it) and photos in motion (half as much again).
        case .gif: return Int(pixels * quality.pick(0.3, 0.38, 0.48, 0.48))
        // At most: flat graphics make a quarter of it.
        case .png: return Int(pixels * (quality == .best ? 2.8 : 1.2))
        case .m4a: return Int(seconds * Double(MovieExport.soundRate(quality)) / 8)
        case .wav: return Int(seconds * Mixer.rate) * 6
        default:
            let sound = audio ? (format == .h264 || format == .hevc ? Double(soundRate) / 8 : Mixer.rate * 6) : 0
            return Int(filled * Double(bitRate) / 8 + seconds * sound)
        }
    }
}
