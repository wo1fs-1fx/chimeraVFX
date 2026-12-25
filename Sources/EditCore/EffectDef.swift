import Foundation

/// Where an effect is filed in the library.
public enum EffectCategory: String, Sendable, Codable, CaseIterable {
    // In this order everywhere: what people come for, then the tools every editor has, then what arranges and repairs.
    case retro, glitch, y2k, print, paint, trippy, light, color, blur, distort, stylize, time, frame, key, generate
    case audio
    case transition

    public var name: String {
        switch self {
        case .color: return "Color"
        case .blur: return "Blur & Sharpen"
        case .light: return "Light & Glow"
        case .distort: return "Distort"
        case .stylize: return "Stylize"
        case .paint: return "Paint & Sketch"
        case .retro: return "Tape, TV & Film"
        case .print: return "Dither, Print & Grunge"
        case .glitch: return "Glitch"
        case .y2k: return "Y2K"
        case .trippy: return "Trippy"
        case .key: return "Key & Cutout"
        case .generate: return "Generate"
        case .time: return "Time"
        case .frame: return "Framing"
        case .audio: return "Sound"
        case .transition: return "Transitions"
        }
    }

    /// An SF Symbol.
    public var symbol: String {
        switch self {
        case .color: return "paintpalette"
        case .blur: return "drop"
        case .light: return "sun.max"
        case .distort: return "water.waves"
        case .stylize: return "wand.and.stars"
        case .paint: return "paintbrush.pointed"
        case .retro: return "tv"
        case .print: return "circle.grid.3x3"
        case .glitch: return "bolt.horizontal"
        case .y2k: return "opticaldisc"
        case .trippy: return "tornado"
        case .key: return "person.crop.rectangle"
        case .generate: return "sparkles"
        case .time: return "clock.arrow.circlepath"
        case .frame: return "crop"
        case .audio: return "waveform"
        case .transition: return "rectangle.righthalf.inset.filled.arrow.right"
        }
    }
}

/// One step of drawing an effect.
public struct Pass: Sendable {
    public enum Work: Sendable {
        /// A shader function of the effect: `float4 name(FX fx, P p)`.
        case shader(String)
        /// A Gaussian blur of the step before (or of the source for the first step), done by the engine.
        /// The radius is in reference pixels (like `px` settings); `linear` blurs in linear light, which keeps highlights bright.
        case blur(radius: @Sendable (ParamValues) -> Double, linear: Bool)
    }

    public let work: Work
    /// The size of this step's picture, relative to the source: 0.5 is half width and height. Shaders don't have to care.
    public let scale: Double
    /// How often it runs, each time on its own result (`fx.iter` counts).
    public let times: @Sendable (ParamValues) -> Int
    /// Read by this step as `fx.prev`: the step before, or the one with this index (-1 is the source).
    public let input: Int?

    public static func run(_ function: String, scale: Double = 1, input: Int? = nil, times: @escaping @Sendable (ParamValues) -> Int = { _ in 1 }) -> Pass {
        Pass(work: .shader(function), scale: scale, times: times, input: input)
    }

    public static func blur(scale: Double = 1, linear: Bool = false, input: Int? = nil, _ radius: @escaping @Sendable (ParamValues) -> Double) -> Pass {
        Pass(work: .blur(radius: radius, linear: linear), scale: scale, times: { _ in 1 }, input: input)
    }
}

/// Something an effect draws with besides the picture. Shaders read them with `fx.aux(i, uv)` in the order given.
public enum EffectAsset: Sendable {
    public struct Line: Sendable, Hashable {
        public var text: String
        /// Percent of the picture. The anchor is the corner or side of the text that sits there: (0, 0) top left, (1, 1) bottom right.
        public var at: Vec2
        public var anchor: Vec2
        /// Reference pixels.
        public var size: Double
        public var color: RGBA
        public var font: String
        public var weight: Double
        public var tracking: Double
        /// In a picture that is narrower than this (reference pixels), the letters shrink with it.
        public var made = 0.0
        /// Where the line below it sits (percent). In a low picture it moves up as far as it takes to stay clear of that.
        public var over: Double?
        public init(_ text: String, at: Vec2, anchor: Vec2 = Vec2(0, 0), size: Double = 40, color: RGBA = .white, font: String = "Archivo", weight: Double = 700, tracking: Double = 0) {
            self.text = text; self.at = at; self.anchor = anchor; self.size = size; self.color = color; self.font = font; self.weight = weight; self.tracking = tracking
        }
    }

    /// Where a clip or transition is right now.
    public struct Moment: Sendable, Hashable {
        /// Seconds since the clip started, its length, and how far it is (0…1).
        public var time: Double, duration: Double, progress: Double
        /// The picture's width divided by its height.
        public var aspect: Double
        public init(time: Double, duration: Double, progress: Double, aspect: Double) { self.time = time; self.duration = duration; self.progress = progress; self.aspect = aspect }
    }

    /// Text drawn over a clear picture the size of the clip (date stamps, REC, PLAY). Called for every frame: `clock` is the time in the clip.
    case lines(@Sendable (ParamValues, _ clock: Double) -> [Line])
    /// The same for text that depends on the clip's length or shape (a percentage, a countdown to its end).
    case linesAt(@Sendable (ParamValues, Moment) -> [Line])
    /// Letters side by side in one row of square cells, white on clear, for effects that draw with characters.
    case glyphs(@Sendable (ParamValues) -> (letters: String, font: String))
    /// A 128×128 blue-noise tile, repeating: even-looking randomness for dithering.
    case blueNoise
    /// The image or video chosen in a `media` setting (clear when there is none).
    case media(String)
    /// The person or main subject of the picture, white on black, found by Vision. `fx.has(i)` is false when there is none.
    case subject
    /// Where faces are: 24 columns, of which the first ones are used. Upper row: the middle of a face and half of its size, in parts of the
    /// picture. Lower row: how far it is tilted, in radians. The largest comes first; `fx.has(i)` is false when there is none.
    case faces
    /// An asset that is only needed with some settings. Without them it is clear and `fx.has(i)` is false.
    indirect case when(@Sendable (ParamValues) -> Bool, EffectAsset)
    /// The sound playing now: 64 columns from low to high frequencies (0…1) in the top row, the waveform (0.5 is silence) in the bottom row.
    case sound
}

/// Earlier pictures an effect needs.
public enum EffectMemory: Sendable {
    case none
    /// Its input stands still for a while: so many pictures a second, or every one of them with 0. For what is printed or drawn picture by picture.
    case held(@Sendable (ParamValues) -> Double)
    /// `fx.before(uv)`: its input one frame ago.
    case previousFrame
    /// `fx.echo(i, uv)`, i from 0 to count-1: its input at other times, in seconds relative to now (negative is the past). At most 8.
    /// `time` is where the clip is now, for effects that hold frames.
    case frames(@Sendable (ParamValues, _ fps: Double, _ time: Double) -> [Double])
    /// `fx.last(uv)`: its own result one frame ago (and `fx.before`), for trails and feedback. After a jump in time the engine
    /// first runs the given number of earlier frames, so a frame always looks the same however it is reached.
    case feedback(warmup: @Sendable (ParamValues) -> Int)

    /// When the picture held at `time` was taken, in seconds from now, at `rate` pictures a second. In shaders, `floor(fx.time * rate + 0.01)` is its number.
    public static func hold(_ rate: Double, _ time: Double) -> Double { (time * rate + 0.01).rounded(.down) / rate - time }

    /// How many frames a feedback effect may ask to run first.
    public static let longest = 120

    /// How many seconds ago the oldest picture is that it asks for. Never less than 0: right where the next one is taken, rounding can put that a hair ahead of now.
    /// - Parameters:
    ///   - time: where its own clock is, which begins with the clip or with what that was cut from.
    ///   - own: for one that builds on its own last result: how many frames of the past it still needs of those it would need without that.
    public func past(_ v: ParamValues, fps: Double, time: Double, own: (Int) -> Int = { $0 }) -> Double {
        switch self {
        case .none: 0
        case .held(let rate): rate(v) > 0 ? max(0, -EffectMemory.hold(rate(v), time)) : 0
        case .previousFrame: 1 / fps
        case .frames(let f): max(0, -(f(v, fps, time).min() ?? 0))
        case .feedback(let warmup): Double(max(0, own(min(max(1, min(EffectMemory.longest, warmup(v))), max(0, (time * fps).whole)) + 1))) / fps
        }
    }

    /// How many seconds from now the newest one is.
    public func future(_ v: ParamValues, fps: Double, time: Double) -> Double {
        switch self {
        case .held(let rate): rate(v) > 0 ? max(0, EffectMemory.hold(rate(v), time)) : 0
        case .frames(let f): max(0, f(v, fps, time).max() ?? 0)
        default: 0
        }
    }
}

/// Settings with a name: a starting point people can click and agents can ask for.
public struct EffectPreset: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let values: [String: Value]
    public init(_ name: String, _ values: [String: Value]) { self.id = Slug.make(name); self.name = name; self.values = values }
}

/// An effect, generator, transition or sound effect in the library. It is data: the settings make its
/// controls and its docs, the shader text draws it. See docs/EFFECTS.md for how to write one.
public struct EffectDef: Sendable, Identifiable {
    public enum Kind: String, Sendable, Codable { case filter, generator, transition, audio }

    public let id: String
    public let name: String
    public let kind: Kind
    public let category: EffectCategory
    /// One line on what it does and when to use it.
    public let about: String
    /// Other words people search for.
    public let tags: [String]
    public let params: [ParamSpec]
    public let presets: [EffectPreset]
    public let passes: [Pass]
    /// Metal functions, on top of the prelude (docs/EFFECTS.md).
    public let shader: String
    public let assets: [EffectAsset]
    public let memory: EffectMemory
    /// It moves by itself (noise, flicker), so it can't be drawn once and kept.
    public let animated: Bool
    /// It plays the clip itself at another pace (`echo` asks for moments between two frames): with the clip's `slowMotion` those are between its pictures, too.
    public let slows: Bool
    /// With these settings it stands still after all (a speed of 0), so its picture of a photo or title is drawn once.
    public let still: (@Sendable (ParamValues) -> Bool)?
    /// Room it needs around the picture, in reference pixels (glows, shadows). `.infinity` is as far as the frame's edges.
    public let margin: (@Sendable (ParamValues) -> Double)?
    /// Drawn by Swift code in EditRender (registered under the same id) instead of the shader.
    public let custom: Bool
    /// What its preview in the library is shown on.
    public let stage: Stage
    /// The moment (in seconds) its still picture in the library shows, for effects that only do something now and then. For
    /// transitions: how far through (below 1), where half way isn't telling.
    public let poster: Double
    /// Transitions: the seconds they usually take, and the curve they run on, until somebody changes them.
    public let length: Double, curve: String
    /// Settings its picture in the library is made with, when the default ones change nothing (color correction) or little.
    public let showcase: [String: Value]
    /// What it counts on with these settings, for shaders with `fx.beat`, `fx.beats` or `fx.loud`: without beat markers or sound people
    /// would wait in vain. (What only adds a little to an effect that moves anyway isn't worth a word.)
    public let follows: (@Sendable (ParamValues) -> Set<EffectNeed>)?
    /// Its shader listens to how loud the sound is. (Mixing it takes a moment, so nobody else asks.)
    public let hears: Bool
    /// It draws nothing: its settings are only there for expressions to read, so the picture goes past it.
    public var onlyHolds: Bool { kind == .filter && passes.isEmpty && !custom }
    /// It didn't come with the app: its shader is kept on a leash.
    public let foreign: Bool
    /// Another number for every definition that is made. Shaders and pictures kept from an effect are only good for the same version of
    /// it: somebody who changes an effect of their own keeps its id.
    public let version = EffectDef.count.next()
    private static let count = Counter()

    public enum Stage: Sendable {
        /// The whole sample picture.
        case picture
        /// The same at several moments side by side, for what flashes or goes dark.
        case moments
        /// The sample scene, for what only shows on things that move by themselves: someone walks there. A person's own picture stands still.
        case walking
        /// Someone cut out of it, for effects that work around the edges (shadows, outlines).
        case cutout
        /// The same up close, for tools that work on the edges themselves.
        case edge
        /// Someone in the dark, for effects made of light (those in the light category stand in the dark anyway).
        case dark
        /// A word, for effects that are made for titles.
        case title
        /// An upright clip in the middle of a wide frame, for what fills the empty room beside it.
        case upright
        /// Someone in front of a green screen.
        case greenScreen
        /// A close-up that is a little soft, for tools that work on fine detail: a card is too small to show it otherwise.
        case close
        /// A face up close, with spots and blotches. (On a picture of someone: their own.)
        case face
        /// A close-up full of specks, as from a camera in the dark.
        case noisy
        /// Light that jumps from picture to picture.
        case flickering
        /// Filmed by a hand that trembles.
        case shaky

        /// What takes something away is best seen next to the picture as it was.
        public var compares: Bool {
            switch self {
            case .edge, .greenScreen, .close, .face, .noisy, .flickering, .shaky: return true
            case .picture, .moments, .walking, .cutout, .dark, .title, .upright: return false
            }
        }
    }

    public init(_ id: String, _ name: String, _ category: EffectCategory, kind: Kind = .filter, about: String, tags: [String] = [], params: [ParamSpec], presets: [EffectPreset] = [],
                passes: [Pass] = [.run("effect")], assets: [EffectAsset] = [], memory: EffectMemory = .none, animated: Bool = false, slows: Bool = false,
                still: (@Sendable (ParamValues) -> Bool)? = nil, margin: (@Sendable (ParamValues) -> Double)? = nil, custom: Bool = false, stage: Stage = .picture, poster: Double = 1, length: Double = 0.5, curve: String = "easyEase", showcase: [String: Value] = [:],
                follows: (@Sendable (ParamValues) -> Set<EffectNeed>)? = nil, foreign: Bool = false, shader: String = "") {
        self.id = id; self.name = name; self.kind = kind; self.category = category; self.about = about; self.tags = tags; self.params = params; self.presets = presets
        self.passes = passes; self.shader = shader; self.foreign = foreign; self.hears = EffectDef.hears(shader); self.assets = assets; self.memory = memory; self.animated = animated; self.slows = slows; self.still = still; self.margin = margin; self.custom = custom; self.stage = stage; self.poster = poster; self.length = length; self.curve = curve; self.showcase = showcase; self.follows = follows
    }

    /// (Looked for in the bytes: letter by letter it took 45 ms for all shaders, at every start.)
    private static func hears(_ shader: String) -> Bool {
        var s = shader
        return s.withUTF8 { u in "fx.loud".utf8.withContiguousStorageIfAvailable { w in memmem(u.baseAddress ?? w.baseAddress!, u.count, w.baseAddress!, w.count) != nil } ?? shader.contains("fx.loud") }
    }

    public func param(_ id: String) -> ParamSpec? { params.first { $0.id == id } ?? (id == "mix" && hasMix ? ClipProps.mix : nil) }
    /// Its settings and, for effects and generators, how much of it shows.
    public var allParams: [ParamSpec] { hasMix ? params + [ClipProps.mix] : params }
    private var hasMix: Bool { kind == .generator || kind == .filter && !onlyHolds }

    /// Its default settings, with some replaced.
    public func values(_ over: [String: Value] = [:]) -> ParamValues {
        var v: [String: Value] = [:]
        for p in allParams { v[p.id] = over[p.id].flatMap { p.coerce($0) } ?? p.def }
        return ParamValues(v)
    }
}

/// Counts, on any thread.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}

/// Every effect the app knows. Filled once at startup by EditEffects.
public final class EffectRegistry: @unchecked Sendable {
    public static let shared = EffectRegistry()
    private let lock = NSLock()
    private var list: [EffectDef] = []
    private var index: [String: EffectDef] = [:]
    private var found: [String: (version: Int, text: SearchText)] = [:]
    private var count = 0

    public func register(_ defs: [EffectDef]) {
        change {
            for d in defs {
                if index[d.id]?.version != d.version { count += 1 }
                if index[d.id] == nil { list.append(d) } else { list.removeAll { $0.id == d.id }; list.append(d) }
                index[d.id] = d
            }
        }
    }

    /// Takes an effect out of the lists. Clips that have it keep it until the app is started again.
    public func retire(_ id: String) {
        change {
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            list.remove(at: i)
            count += 1
        }
    }

    private func change(_ f: () -> Void) {
        lock.lock()
        let before = count
        f()
        let news = count != before
        lock.unlock()
        if news { NotificationCenter.default.post(name: EffectRegistry.changed, object: nil) }
    }

    /// Posted, on any thread, when effects or the person's own stacks are new, changed or taken out.
    public static let changed = Notification.Name("chimeraedit.effects.changed")
    /// Goes up at the same time.
    public var changes: Int { lock.lock(); defer { lock.unlock() }; return count }

    public var all: [EffectDef] { lock.lock(); defer { lock.unlock() }; return list }
    public subscript(_ id: String) -> EffectDef? { lock.lock(); defer { lock.unlock() }; return index[id] }

    /// The effect a word stands for: its id, its name, a tag, or close to one.
    public func find(_ s: String, kinds: Set<EffectDef.Kind>? = nil) -> EffectDef? {
        let k = Easing.key(s)
        guard !k.isEmpty else { return nil }
        let pool = all.filter { kinds?.contains($0.kind) ?? true }
        if let d = pool.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return d }
        if let d = pool.first(where: { $0.tags.contains { Easing.key($0) == k } }) { return d }
        let near = pool.filter { Easing.key($0.name).contains(k) || Easing.key($0.id).contains(k) }
        return near.min { $0.name.count < $1.name.count }
    }

    /// Search results, best first: matches in the name, then tags, then the description.
    public func search(_ query: String, kinds: Set<EffectDef.Kind>? = nil, category: EffectCategory? = nil) -> [EffectDef] {
        ranked(query, kinds: kinds, category: category).map { $0.def }
    }

    /// The same, with how well each one fits. Without words everything fits.
    public func ranked(_ query: String, kinds: Set<EffectDef.Kind>? = nil, category: EffectCategory? = nil) -> [(def: EffectDef, score: Int)] {
        let words = SearchWords(query)
        let pool = all.filter { (kinds?.contains($0.kind) ?? true) && (category == nil || $0.category == category) }
        if words.isEmpty { return pool.map { ($0, 0) } }
        return SearchText.ranked(zip(pool, texts(pool)).map { ($0, $1) }, words).map { ($0.item, $0.fit.score) }
    }

    /// What is searched of each, made once.
    private func texts(_ pool: [EffectDef]) -> [SearchText] {
        lock.lock(); defer { lock.unlock() }
        return pool.map { d in
            if let t = found[d.id], t.version == d.version { return t.text }
            let t = SearchText(d)
            found[d.id] = (d.version, t)
            return t
        }
    }
}
