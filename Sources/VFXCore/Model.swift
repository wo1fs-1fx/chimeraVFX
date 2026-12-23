import Foundation

public typealias ID = String

// MARK: - Clips

public enum ClipKind: String, Codable, Sendable, CaseIterable {
    case video, image, audio, text, shape, solid
    /// Its effects change everything below it.
    case adjustment
    /// Another composition, played as one clip.
    case comp
    /// Draws nothing; other clips follow it as their parent.
    case null

    /// Kinds that have a picture.
    public var isVisual: Bool { self != .audio && self != .null }
    public var hasAudio: Bool { self == .audio || self == .video || self == .comp }
    /// Kinds that play a source with its own length.
    public var hasSourceTime: Bool { self == .video || self == .audio || self == .comp }
}

public enum BlendMode: String, Codable, Sendable, CaseIterable {
    case normal, dissolve
    case darken, multiply, colorBurn, linearBurn
    case lighten, screen, colorDodge, add
    case overlay, softLight, hardLight, vividLight, linearLight, pinLight, hardMix
    case difference, exclusion, subtract, divide
    case hue, saturation, color, luminosity
    /// Keeps what is below only where this clip is (or isn't).
    case stencil, silhouette

    public var name: String {
        switch self {
        case .colorBurn: return "Color Burn"
        case .linearBurn: return "Linear Burn"
        case .colorDodge: return "Color Dodge"
        case .softLight: return "Soft Light"
        case .hardLight: return "Hard Light"
        case .vividLight: return "Vivid Light"
        case .linearLight: return "Linear Light"
        case .pinLight: return "Pin Light"
        case .hardMix: return "Hard Mix"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

/// How a picture fills the frame at 100 % scale.
public enum FitMode: String, Codable, Sendable, CaseIterable {
    /// All of it shows.
    case fit
    /// The frame is covered.
    case fill
    case stretch
    /// One source pixel is one frame pixel.
    case none
}

/// What a video shows between two of its pictures: slowed down, on a speed ramp, or with fewer pictures a second than the composition.
public enum SlowMotion: String, Codable, Sendable, CaseIterable {
    /// The one before, until the next one is there.
    case repeatFrames
    /// Both, one over the other.
    case blendFrames
    /// A new one, in which everything has moved on by its part of the way.
    case opticalFlow

    public var name: String {
        switch self {
        case .repeatFrames: return "Repeat Frames"
        case .blendFrames: return "Blend Frames"
        case .opticalFlow: return "Optical Flow"
        }
    }
}

/// Another clip whose picture decides where this one shows.
public struct Matte: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case alpha, luma }
    public var clip: ID
    public var kind: Kind
    public var inverted: Bool
    public init(clip: ID, kind: Kind = .alpha, inverted: Bool = false) { self.clip = clip; self.kind = kind; self.inverted = inverted }

    enum CodingKeys: String, CodingKey, CaseIterable { case clip, kind, inverted }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        self.init(clip: try f.need(ID.self, .clip), kind: f.opt(Kind.self, .kind) ?? .alpha, inverted: f.opt(Bool.self, .inverted) ?? false)
    }
}

public struct Mask: Codable, Hashable, Sendable, Identifiable {
    public enum Shape: String, Codable, Sendable, CaseIterable { case rectangle, ellipse, path }
    public enum Mode: String, Codable, Sendable, CaseIterable { case add, subtract, intersect, difference }

    public var id: ID
    public var name: String
    public var shape: Shape
    public var mode: Mode
    public var inverted: Bool
    public var enabled: Bool
    /// See ClipProps.mask.
    public var props: [String: Prop]

    public init(id: ID, name: String = "Mask", shape: Shape = .ellipse, mode: Mode = .add, inverted: Bool = false, enabled: Bool = true, props: [String: Prop] = [:]) {
        self.id = id; self.name = name; self.shape = shape; self.mode = mode; self.inverted = inverted; self.enabled = enabled; self.props = props
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, shape, mode, inverted, enabled, props }
    /// Without an id it gets one from the project.
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        self.init(id: f.opt(ID.self, .id) ?? "", name: f.opt(String.self, .name) ?? "Mask", shape: f.opt(Shape.self, .shape) ?? .ellipse, mode: f.opt(Mode.self, .mode) ?? .add,
                  inverted: f.opt(Bool.self, .inverted) ?? false, enabled: f.opt(Bool.self, .enabled) ?? true, props: f.props(.props) { ClipProps.maskIndex[$0] })
    }
}

/// An effect on a clip: which one, and its settings (only those that differ from the defaults).
public struct Effect: Codable, Hashable, Sendable, Identifiable {
    public var id: ID
    /// An `EffectDef.id`.
    public var type: String
    /// What it is called, when that isn't what it is in the library. Expressions find it by that.
    public var name: String?
    public var enabled: Bool
    public var params: [String: Prop]
    /// Only inside this mask of the clip.
    public var mask: ID?
    /// Seconds it had run when the clip was cut here: what moves by itself runs on instead of beginning again.
    public var ahead = 0.0
    /// The id its random numbers came from before the cut, so that its pattern stays the same.
    public var seed: ID?

    public init(id: ID, type: String, enabled: Bool = true, params: [String: Prop] = [:], mask: ID? = nil) {
        self.id = id; self.type = type; self.enabled = enabled; self.params = params; self.mask = mask
    }

    /// The same effect for another clip, where it begins at the beginning, with random numbers of its own.
    public func copy(_ id: ID) -> Effect {
        var e = self
        e.id = id; e.mask = nil; e.ahead = 0; e.seed = nil
        return e
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, type, name, enabled, params, mask, ahead, seed }
    /// Without an id it gets one from the project.
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder), type = try f.need(String.self, .type), def = EffectRegistry.shared[type]
        self.init(id: f.opt(ID.self, .id) ?? "", type: type, enabled: f.opt(Bool.self, .enabled) ?? true, params: f.props(.params) { def?.param($0) }, mask: f.opt(ID.self, .mask))
        name = f.opt(String.self, .name).flatMap { $0.isEmpty ? nil : $0 }
        ahead = f.opt(Double.self, .ahead)?.asTime ?? 0
        seed = f.opt(ID.self, .seed)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(name, forKey: .name)
        if !enabled { try c.encode(false, forKey: .enabled) }
        if !params.isEmpty { try c.encode(params, forKey: .params) }
        try c.encodeIfPresent(mask, forKey: .mask)
        if ahead != 0 { try c.encode(ahead.tidyTime, forKey: .ahead) }
        try c.encodeIfPresent(seed, forKey: .seed)
    }
}

/// A transition at the start or end of a clip. At a cut it belongs to the incoming clip (`Clip.transitionIn`)
/// and mixes the two; at a free edge it brings the clip in from nothing or takes it away.
public struct Transition: Codable, Hashable, Sendable {
    public enum Align: String, Codable, Sendable, CaseIterable {
        /// Half on each side of the cut.
        case center
        /// Starts at the cut.
        case start
        /// Ends at the cut.
        case end
    }
    /// An `EffectDef.id` of kind transition.
    public var type: String
    public var duration: Double
    public var align: Align
    /// A curve for its progress (see Easing).
    public var ease: String
    public var params: [String: Prop]

    /// Without a length or a curve it takes those its kind usually has.
    public init(type: String, duration: Double? = nil, align: Align = .center, ease: String? = nil, params: [String: Prop] = [:]) {
        let def = duration == nil || ease == nil ? EffectRegistry.shared[type] : nil
        self.type = type; self.duration = duration ?? def?.length ?? 0.5; self.align = align; self.ease = ease ?? def?.curve ?? "easyEase"; self.params = params
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case type, duration, align, ease, params }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder), type = try f.need(String.self, .type), def = EffectRegistry.shared[type]
        self.init(type: type, duration: f.opt(Double.self, .duration).map { max(0, $0).asTime }, align: f.opt(Align.self, .align) ?? .center, ease: f.opt(String.self, .ease),
                  params: f.props(.params) { def?.param($0) })
    }
}

public struct Marker: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case marker, beat, chapter, todo }
    public var id: ID
    public var t: Double
    public var name: String
    public var kind: Kind
    /// A name from Palette, or nil for the theme's.
    public var color: String?
    /// True for a beat that begins a bar.
    public var bar: Bool?

    public init(id: ID, t: Double, name: String = "", kind: Kind = .marker, color: String? = nil, bar: Bool? = nil) {
        self.id = id; self.t = t; self.name = name; self.kind = kind; self.color = color; self.bar = bar
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, t, name, kind, color, bar }
    /// Without an id it gets one from the project.
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        self.init(id: f.opt(ID.self, .id) ?? "", t: max(0, try f.need(Double.self, .t)).asTime, name: f.opt(String.self, .name) ?? "", kind: f.opt(Kind.self, .kind) ?? .marker, color: f.opt(String.self, .color), bar: f.opt(Bool.self, .bar))
    }
}

/// A clip on the timeline (a layer): something shown or heard from `start` for `duration` seconds.
public struct Clip: Hashable, Sendable, Identifiable {
    public var id: ID
    public var name: String
    public var kind: ClipKind
    /// The media item it plays (video, image, audio).
    public var media: ID?
    /// The composition it plays (kind comp).
    public var comp: ID?
    /// 0 is the main lane, 1, 2… lie above it (in front), -1, -2… below (behind; usual for sound).
    public var lane: Int
    /// Seconds from the start of the composition.
    public var start: Double
    public var duration: Double
    /// The first second of the source that is used.
    public var sourceIn: Double
    /// 2 plays twice as fast, 0.5 at half speed.
    public var speed: Double
    public var reversed: Bool
    /// How slow and how fast it can be.
    public static let speeds = 0.01...100.0
    /// Keeps voices at their pitch when the speed changes.
    public var keepPitch: Bool
    /// Of a video. Of a nested composition it is for the videos in it that have none of their own, where it plays slowly.
    public var slowMotion: SlowMotion
    public var enabled: Bool
    public var locked: Bool
    public var muted: Bool
    public var solo: Bool
    /// A name from Palette, or nil for the kind's own color.
    public var color: String?
    /// Moves, turns and scales with this clip.
    public var parent: ID?
    public var blend: BlendMode
    public var fit: FitMode
    public var matte: Matte?
    public var motionBlur: Bool
    /// See ClipProps.
    public var props: [String: Prop]
    public var masks: [Mask]
    public var effects: [Effect]
    public var transitionIn: Transition?
    public var transitionOut: Transition?
    /// Clips with the same link move together (a video and its detached sound).
    public var link: ID?
    public var notes: String?

    public init(id: ID, kind: ClipKind, name: String = "", lane: Int = 0, start: Double = 0, duration: Double = 5) {
        self.id = id
        self.kind = kind
        self.name = name
        self.lane = lane
        self.start = start
        self.duration = duration
        sourceIn = 0; speed = 1; reversed = false; keepPitch = true; slowMotion = .repeatFrames
        enabled = true; locked = false; muted = false; solo = false
        blend = .normal; fit = .fit; motionBlur = false
        props = [:]; masks = []; effects = []
    }

    public var end: Double { start + duration }

    /// True while the clip is on screen (its end belongs to the next clip).
    public func contains(_ t: Double) -> Bool { t >= start - .sameTime && t < end - .sameTime }

    /// The setting a property id stands for, on this kind of clip.
    public func spec(_ id: String) -> ParamSpec? { ClipProps.spec(id, kind) }
    public var specs: [ParamSpec] { ClipProps.specs(for: kind) }

    /// A property, or its default when it was never touched.
    public func prop(_ id: String) -> Prop { props[id] ?? Prop(spec(id)?.def ?? .number(0)) }

    /// Keyframes say which second of its source shows when, instead of its speed.
    public var hasTimeCurve: Bool { !(props["timeRemap"]?.keys.isEmpty ?? true) }

    /// The moment of the source that plays `t` seconds into the clip (before frame rounding; can be outside the source). This is the time
    /// of sound; pictures go by `pictureTime`.
    public func sourceTime(at t: Double) -> Double {
        if let r = props["timeRemap"], !r.keys.isEmpty { return r.keyed(at: t, path: false).number }
        return reversed ? sourceIn + (duration - t) * speed : sourceIn + t * speed
    }

    /// The moment of the source to show for the frame that starts `t` seconds into the clip; `frame` is how long it stays. Where it runs
    /// backwards that is where the frame ends: the last picture the clip uses comes first, and the one at its in-point last.
    public func pictureTime(at t: Double, frame: Double) -> Double {
        hasTimeCurve ? Clip.picture(at: t, frame, sourceTime) : sourceTime(at: reversed ? t + frame : t)
    }

    /// The same along any time curve. Where that jumps at one end of the frame, either side of the jump may be found there. Then the half of
    /// the frame without the jump tells how it goes on.
    static func picture(at t: Double, _ frame: Double, _ source: (Double) -> Double) -> Double {
        let mid = source(t + frame / 2)
        var a = source(t), b = source(t + frame)
        let first = mid - a, second = b - mid
        if first == 0 { return a }
        if first * second < 0 { if abs(first) > abs(second) { a = 2 * mid - b } else { b = 2 * mid - a } }
        return min(a, b)
    }

    /// True when it plays backwards; with a time curve, when that ends earlier in the source than it began.
    public var playsBackwards: Bool {
        guard let r = props["timeRemap"], let a = r.keys.first, let b = r.keys.last else { return reversed }
        return b.v.number < a.v.number
    }

    /// Seconds of source the clip uses.
    public var sourceDuration: Double { duration * speed }
    /// The seconds of source that are seen, from the earliest to the latest: a time remap says that, as far as the clip reaches.
    public var sourceSeen: ClosedRange<Double> {
        guard hasTimeCurve else { return sourceIn...(sourceIn + max(0, sourceDuration)) }
        let t = [0, duration] + (props["timeRemap"]?.keys.map(\.t).filter { $0 > 0 && $0 < duration } ?? []), s = t.map(sourceTime)
        return (s.min() ?? 0)...(s.max() ?? 0)
    }

    /// Plays it backwards, or forwards again: every frame shows what the one as far from the other end showed. With a time remap, its
    /// keyframes are turned round.
    public mutating func reverse() {
        guard var r = props["timeRemap"], let a = r.keys.first?.t, let b = r.keys.last?.t else { reversed.toggle(); return }
        r.reverseKeys(path: false)
        // They may reach past the clip or fill only a part of it. (A loop goes round between them, wherever they are.)
        if r.expression == nil { r.shiftKeys(by: duration - a - b) }
        props["timeRemap"] = r
    }

    /// For a copy that has its new id: random numbers of its own. The parts of a clip that was cut share theirs, so that a wiggle goes on
    /// from one to the next, and so do their copies: `ids` says which clip became which.
    public mutating func reseed(_ ids: inout [ID: ID]) {
        let me = id
        eachProp { _, p in
            guard let s = p.seed else { return }
            let dot = s.firstIndex(of: ".") ?? s.endIndex, from = String(s[..<dot])
            if ids[from] == nil { ids[from] = me }
            p.seed = (ids[from] ?? me) + s[dot...]
        }
        for i in effects.indices {
            guard let s = effects[i].seed else { continue }
            if ids[s] == nil { ids[s] = effects[i].id }
            effects[i].seed = ids[s]
        }
    }

    /// Changes all its properties, those of its effects and masks too, each with the key its errors and random numbers go by.
    public mutating func eachProp(_ change: (_ key: String, inout Prop) -> Void) {
        for x in props.keys { change("\(id).\(x)", &props[x]!) }
        for i in effects.indices { for x in effects[i].params.keys { change("\(id).\(effects[i].id).\(x)", &effects[i].params[x]!) } }
        for i in masks.indices { for x in masks[i].props.keys { change("\(id).\(masks[i].id).\(x)", &masks[i].props[x]!) } }
    }
}

extension Clip {
    /// Whether `slowMotion` is of any use to it: a video, or a nested composition with one in it, however deep.
    public func playsVideo(in p: Project) -> Bool {
        var seen: Set<ID> = []
        return kind == .video || kind == .comp && p.showsVideo(comp, &seen)
    }
}
private extension Project {
    /// Looks into each composition once, however often it is used.
    func showsVideo(_ id: ID?, _ seen: inout Set<ID>) -> Bool {
        guard let c = comp(id), seen.insert(c.id).inserted else { return false }
        return c.clips.contains { $0.kind == .video } || c.clips.contains { $0.kind == .comp && showsVideo($0.comp, &seen) }
    }
}

extension Clip: Codable {
    /// Seconds. Whatever is longer in a file is a mistake.
    static let longest = 360_000.0

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, kind, media, comp, lane, start, duration, `in`, speed, reversed, keepPitch, slowMotion, enabled, locked, muted, solo, color, parent, blend, fit, matte, motionBlur
        case props, masks, effects, transitionIn, transitionOut, link, notes
    }

    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        func opt<T: Decodable>(_ type: T.Type, _ k: CodingKeys) -> T? { f.opt(type, k) }
        self.init(id: try f.need(ID.self, .id), kind: try f.need(ClipKind.self, .kind), name: opt(String.self, .name) ?? "",
                  lane: min(max(opt(Int.self, .lane) ?? 0, -1000), 1000), start: try f.need(Double.self, .start).asTime, duration: try f.need(Double.self, .duration))
        // (It may be a frame longer, on whole frames.)
        if duration > Clip.longest + 1 { f.notes?.add(decoder.codingPath, "it was \(duration.short) seconds long, so it was cut off after 100 hours"); duration = Clip.longest }
        media = opt(ID.self, .media)
        comp = opt(ID.self, .comp)
        sourceIn = max(0, opt(Double.self, .in) ?? 0).asTime
        // -1 is how others write backwards.
        let pace = opt(Double.self, .speed) ?? 1
        speed = abs(pace).clamped(Clip.speeds.lowerBound, Clip.speeds.upperBound)
        if speed != abs(pace) { f.notes?.add(decoder.codingPath, "it can't play \(pace.short) times as fast, so it is \(speed.short) times now") }
        reversed = opt(Bool.self, .reversed) ?? false || pace < 0
        keepPitch = opt(Bool.self, .keepPitch) ?? true
        slowMotion = opt(SlowMotion.self, .slowMotion) ?? .repeatFrames
        enabled = opt(Bool.self, .enabled) ?? true
        locked = opt(Bool.self, .locked) ?? false
        muted = opt(Bool.self, .muted) ?? false
        solo = opt(Bool.self, .solo) ?? false
        color = opt(String.self, .color)
        parent = opt(ID.self, .parent)
        blend = opt(BlendMode.self, .blend) ?? .normal
        fit = opt(FitMode.self, .fit) ?? .fit
        matte = opt(Matte.self, .matte)
        motionBlur = opt(Bool.self, .motionBlur) ?? false
        props = f.props(.props) { [kind] in ClipProps.spec($0, kind) }
        masks = f.list(Mask.self, .masks)
        effects = f.list(Effect.self, .effects)
        transitionIn = opt(Transition.self, .transitionIn)
        transitionOut = opt(Transition.self, .transitionOut)
        link = opt(ID.self, .link)
        notes = opt(String.self, .notes)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(media, forKey: .media)
        try c.encodeIfPresent(comp, forKey: .comp)
        try c.encode(lane, forKey: .lane)
        try c.encode(start.tidyTime, forKey: .start)
        try c.encode(duration.tidyTime, forKey: .duration)
        if sourceIn.tidyTime != 0 { try c.encode(sourceIn.tidyTime, forKey: .in) }
        if speed != 1 { try c.encode(speed.tidy, forKey: .speed) }
        if reversed { try c.encode(true, forKey: .reversed) }
        if !keepPitch { try c.encode(false, forKey: .keepPitch) }
        if slowMotion != .repeatFrames { try c.encode(slowMotion, forKey: .slowMotion) }
        if !enabled { try c.encode(false, forKey: .enabled) }
        if locked { try c.encode(true, forKey: .locked) }
        if muted { try c.encode(true, forKey: .muted) }
        if solo { try c.encode(true, forKey: .solo) }
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(parent, forKey: .parent)
        if blend != .normal { try c.encode(blend, forKey: .blend) }
        if fit != .fit { try c.encode(fit, forKey: .fit) }
        try c.encodeIfPresent(matte, forKey: .matte)
        if motionBlur { try c.encode(true, forKey: .motionBlur) }
        if !props.isEmpty { try c.encode(props, forKey: .props) }
        if !masks.isEmpty { try c.encode(masks, forKey: .masks) }
        if !effects.isEmpty { try c.encode(effects, forKey: .effects) }
        try c.encodeIfPresent(transitionIn, forKey: .transitionIn)
        try c.encodeIfPresent(transitionOut, forKey: .transitionOut)
        try c.encodeIfPresent(link, forKey: .link)
        try c.encodeIfPresent(notes, forKey: .notes)
    }
}

// MARK: - Media

public enum MediaKind: String, Codable, Sendable, CaseIterable { case video, image, audio }

/// A file the project uses. Videos stay where they are; pasted or generated files are kept in the project's assets folder.
public struct MediaItem: Codable, Hashable, Sendable, Identifiable {
    public var id: ID
    public var name: String
    public var kind: MediaKind
    /// A full path, or "asset:<name>" for a file in the project's assets folder.
    public var path: String
    /// Finds the file again after it was moved or renamed.
    public var bookmark: Data?
    /// Seconds (0 for images).
    public var duration: Double
    /// Pixels as shown (after rotation).
    public var width: Int
    public var height: Int
    public var fps: Double
    public var hasAudio: Bool
    public var hdr: Bool
    public var codec: String?
    public var bytes: Int?
    /// What analysis found, kept so it isn't done twice.
    public var beats: [Double]?
    /// Those of them that begin a bar.
    public var bars: [Double]?
    public var bpm: Double?
    public var scenes: [Double]?
    /// Whether somebody talks in it.
    public var spoken: Bool?
    /// What the picture shows (for agents that can't look at it).
    public var labels: [String]?
    public var notes: String?

    public init(id: ID, name: String, kind: MediaKind, path: String, duration: Double = 0, width: Int = 0, height: Int = 0, fps: Double = 0, hasAudio: Bool = false) {
        self.id = id; self.name = name; self.kind = kind; self.path = path; self.duration = duration; self.width = width; self.height = height; self.fps = fps
        self.hasAudio = hasAudio; hdr = false
    }

    /// The path as people read it: only the name for a file in the project's own folder.
    public var place: String { path.hasPrefix("asset:") ? String(path.dropFirst(6)) : path }

    /// A sound file in which nobody is known to talk.
    public var isMusic: Bool { kind == .audio && spoken != true }

    /// This item with another file, or with its own after that was changed. What was found out about the old one (beats, cuts, what it shows)
    /// only stays when the new one is as large and as long.
    public func playing(_ file: MediaItem) -> MediaItem {
        var m = file
        m.id = id; m.name = name; m.notes = notes
        if file.bytes == bytes, abs(file.duration - duration) < 1e-3 { m.beats = beats; m.bars = bars; m.bpm = bpm; m.scenes = scenes; m.spoken = spoken; m.labels = labels }
        return m
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, kind, path, bookmark, duration, width, height, fps, hasAudio, hdr, codec, bytes, beats, bars, bpm, scenes, spoken, labels, notes }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        func opt<T: Decodable>(_ type: T.Type, _ k: CodingKeys) -> T? { f.opt(type, k) }
        self.init(id: try f.need(ID.self, .id), name: opt(String.self, .name) ?? "", kind: try f.need(MediaKind.self, .kind), path: try f.need(String.self, .path),
                  duration: max(0, opt(Double.self, .duration) ?? 0).asTime, width: min(max(opt(Int.self, .width) ?? 0, 0), 100_000), height: min(max(opt(Int.self, .height) ?? 0, 0), 100_000),
                  fps: (opt(Double.self, .fps) ?? 0).clamped(0, 1000), hasAudio: opt(Bool.self, .hasAudio) ?? false)
        bookmark = opt(Data.self, .bookmark)
        hdr = opt(Bool.self, .hdr) ?? false
        codec = opt(String.self, .codec)
        bytes = opt(Int.self, .bytes)
        beats = opt([Double].self, .beats)
        bars = opt([Double].self, .bars)
        bpm = opt(Double.self, .bpm)
        scenes = opt([Double].self, .scenes)
        spoken = opt(Bool.self, .spoken)
        labels = opt([String].self, .labels)
        notes = opt(String.self, .notes)
    }
}

// MARK: - Compositions

/// Settings of one lane, when they differ from the defaults.
public struct Lane: Codable, Hashable, Sendable {
    public var name: String?
    public var muted: Bool
    public var hidden: Bool
    public var locked: Bool
    public init(name: String? = nil, muted: Bool = false, hidden: Bool = false, locked: Bool = false) { self.name = name; self.muted = muted; self.hidden = hidden; self.locked = locked }

    enum CodingKeys: String, CodingKey, CaseIterable { case name, muted, hidden, locked }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        self.init(name: f.opt(String.self, .name), muted: f.opt(Bool.self, .muted) ?? false, hidden: f.opt(Bool.self, .hidden) ?? false, locked: f.opt(Bool.self, .locked) ?? false)
    }
}

/// A frame with a timeline of clips. A project has a main one; more can be nested in it as clips.
public struct Comp: Hashable, Sendable, Identifiable {
    public var id: ID
    public var name: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var background: RGBA
    public var clips: [Clip]
    public var markers: [Marker]
    public var lanes: [Int: Lane]
    /// The main lane (0) closes its gaps by itself, and clips above follow the ones they are attached to.
    public var magnetic: Bool
    /// Degrees the shutter is open, for clips with motion blur. 180 looks like film.
    public var shutter: Double
    /// A part to play and export, instead of everything.
    public var rangeIn: Double?
    public var rangeOut: Double?
    /// A fixed length, instead of ending with the last clip.
    public var fixedDuration: Double?

    public init(id: ID, name: String, width: Int = 1920, height: Int = 1080, fps: Double = 30) {
        self.id = id; self.name = name; self.width = width; self.height = height; self.fps = fps
        background = .black; clips = []; markers = []; lanes = [:]; magnetic = true; shutter = 180
    }

    /// What a frame can be wide and high.
    public static let sides = 16...8192

    public var size: Vec2 { Vec2(Double(width), Double(height)) }
    /// Seconds in one frame.
    public var frame: Double { 1 / rate.value }
    public var rate: FrameRate { FrameRate(fps) }
    /// How many comp pixels make one reference pixel (effects are set for a 1080-line frame).
    public var unit: Double { Double(min(width, height)) / 1080 }

    /// Where the last clip ends (or the fixed length).
    public var duration: Double { fixedDuration ?? clips.reduce(0) { max($0, $1.end) } }

    public func clip(_ id: ID?) -> Clip? { id.flatMap { i in clips.first { $0.id == i } } }
    public func index(_ id: ID?) -> Int? { id.flatMap { i in clips.firstIndex { $0.id == i } } }
    /// A name that no clip has yet: "Rectangle", then "Rectangle 2". Lists and expressions know clips by their names.
    public func freeName(_ n: String) -> String {
        let taken = Set(clips.map(\.name))
        return n.isEmpty || !taken.contains(n) ? n : (2...).lazy.map { "\(n) \($0)" }.first { !taken.contains($0) } ?? n
    }

    /// The nearest frame boundary.
    public func snapToFrame(_ t: Double) -> Double { rate.time(ofFrame: rate.nearestFrame(t)) }
    public func lane(_ i: Int) -> Lane { lanes[i] ?? Lane() }
    /// By itself, or with all of its lane.
    public func isLocked(_ k: Clip) -> Bool { k.locked || lane(k.lane).locked }
    /// The first lane from there on downwards that isn't muted.
    public func audible(_ i: Int) -> Int { var l = i; while lane(l).muted { l -= 1 }; return l }
}

extension Comp: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, width, height, fps, background, clips, markers, lanes, magnetic, shutter, rangeIn, rangeOut, fixedDuration }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        func opt<T: Decodable>(_ type: T.Type, _ k: CodingKeys) -> T? { f.opt(type, k) }
        self.init(id: try f.need(ID.self, .id), name: opt(String.self, .name) ?? "Main", width: opt(Int.self, .width) ?? 1920, height: opt(Int.self, .height) ?? 1080, fps: opt(Double.self, .fps) ?? 30)
        let was = (width, height, fps), sides = Comp.sides
        width = min(max(width, sides.lowerBound), sides.upperBound); height = min(max(height, sides.lowerBound), sides.upperBound)
        if !(1...240).contains(fps) { fps = fps > 0 ? fps.clamped(1, 240) : 30 }
        if was != (width, height, fps) { f.notes?.add(decoder.codingPath, "\(was.0)×\(was.1) at \(was.2.short) fps can't be, so it is \(width)×\(height) at \(fps.short) now") }
        background = opt(String.self, .background).flatMap { RGBA($0) } ?? .black
        clips = try f.c.decodeIfPresent([Clip].self, forKey: .clips) ?? []
        markers = f.list(Marker.self, .markers)
        lanes = Dictionary((opt([String: Lane].self, .lanes) ?? [:]).compactMap { k, v in Int(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        shutter = (opt(Double.self, .shutter) ?? 180).clamped(0, 720)
        rangeIn = opt(Double.self, .rangeIn).map { snapToFrame(max(0, $0).asTime) }
        rangeOut = opt(Double.self, .rangeOut).map { snapToFrame(max(0, $0).asTime) }
        fixedDuration = opt(Double.self, .fixedDuration).map { max(frame, snapToFrame(min($0, Clip.longest))) }
        settle(magnetic: opt(Bool.self, .magnetic), f.notes, decoder.codingPath)
        // On its own; in a project all compositions share their ids.
        if decoder.codingPath.isEmpty { var c = [self], m: [MediaItem] = []; _ = Comp.putRight(&c, media: &m, main: 0, counter: 0, notes: f.notes); self = c[0] }
    }

    /// Puts what was read on whole frames, both ends of a clip on their own, so that clips that touched still do. Files round times
    /// (to nine decimals here, to three or two where people and agents write them), and sums of rounded times drift.
    private mutating func settle(magnetic wanted: Bool?, _ notes: ReadingNotes?, _ path: [CodingKey]) {
        var odd = 0
        for i in clips.indices {
            var k = clips[i]
            // One that lies before the start altogether goes there as it is. (Cut off, a frame of it would flash there.)
            let before = k.start < 0 && k.end < frame / 2
            if before { k.start = 0 }
            let a = max(0, rate.nearestFrame(k.start)), b = max(a + 1, rate.nearestFrame(k.end))
            clips[i].start = rate.time(ofFrame: a)
            clips[i].duration = rate.time(ofFrame: b - a)
            let head = clips[i].start - k.start, tail = k.end - clips[i].end
            guard before || abs(head) > .sameTime || abs(tail) > 2 * .sameTime else { continue }
            odd += 1
            // What it plays stays where it was in time: a picture and its sound may have gone to frames on different sides.
            if k.kind.hasSourceTime { clips[i].sourceIn = max(0, k.sourceIn + (k.reversed ? tail : head) * k.speed).asTime }
            clips[i].props["timeRemap"]?.shiftKeys(by: -head)
        }
        if odd > 0 { notes?.add(path, "\(odd == 1 ? "a clip was" : "\(odd) clips were") between two frames, before the start or shorter than a frame, and \(odd == 1 ? "was" : "were") put on whole frames") }
        // Gaps on the main lane are meant, unless the file says that it closes them.
        let row = Timeline.lane(0, of: self), gaps = zip([0] + row.map(\.end), row).contains { abs($1.start - $0) > frame / 2 }
        magnetic = wanted ?? !gaps
        let lanes = clips.map(\.lane), ids = clips.map(\.id)
        // (An id can be there twice still, and these two have to tell the clips apart.)
        var once: Set<ID> = []
        for i in clips.indices where !once.insert(ids[i]).inserted { clips[i].id += "/\(i)" }
        Timeline.pack(&self)
        Timeline.untangle(&self)
        for i in clips.indices { clips[i].id = ids[i] }
        if magnetic, gaps { notes?.add(path, "the main lane of a magnetic timeline has no gaps, so its clips were moved together") }
        let moved = zip(clips, lanes).filter { $0.lane != $1 }.map(\.0.id)
        if !moved.isEmpty { notes?.add(path, "clips lay over each other on a lane, so \(moved.prefix(5).joined(separator: ", "))\(moved.count > 5 ? " and \(moved.count - 5) more" : "") went to free lanes") }
    }

    /// Another frame rate. Clips go to the nearest of its frames, each end on its own, so that those that touched still do.
    public mutating func setRate(_ rate: Double) {
        fps = rate
        (rangeIn, rangeOut, fixedDuration) = (rangeIn.map(snapToFrame), rangeOut.map(snapToFrame), fixedDuration.map(snapToFrame))
        settle(magnetic: magnetic, nil, [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(fps, forKey: .fps)
        try c.encode(background.hex, forKey: .background)
        try c.encode(clips, forKey: .clips)
        if !markers.isEmpty { try c.encode(markers, forKey: .markers) }
        let used = lanes.filter { $0.value != Lane() }
        if !used.isEmpty { try c.encode(Dictionary(uniqueKeysWithValues: used.map { (String($0.key), $0.value) }), forKey: .lanes) }
        try c.encode(magnetic, forKey: .magnetic)
        if shutter != 180 { try c.encode(shutter, forKey: .shutter) }
        try c.encodeIfPresent(rangeIn?.tidyTime, forKey: .rangeIn)
        try c.encodeIfPresent(rangeOut?.tidyTime, forKey: .rangeOut)
        try c.encodeIfPresent(fixedDuration?.tidyTime, forKey: .fixedDuration)
    }
}

/// A frame rate, exact for the film and TV rates (23.976, 29.97, 59.94).
public struct FrameRate: Hashable, Sendable {
    public let num: Int
    public let den: Int

    public init(_ fps: Double) {
        let f = fps.isFinite && fps > 0 ? fps.clamped(1, 240) : 30
        for whole in [24, 30, 48, 60, 120] where abs(f - Double(whole) * 1000 / 1001) < 0.012 {
            num = whole * 1000; den = 1001
            return
        }
        if abs(f - f.rounded()) < 1e-4 { num = Int(f.rounded()); den = 1 } else { num = Int((f * 1000).rounded()); den = 1000 }
    }

    public var value: Double { Double(num) / Double(den) }
    public func time(ofFrame n: Int) -> Double { Double(n) * Double(den) / Double(num) }
    public func nearestFrame(_ t: Double) -> Int { (t * value).whole }
    /// The frame on screen at a time.
    public func frame(at t: Double) -> Int { ((t + .sameTime) * value).rounded(.down).whole }

    public var name: String { den == 1 ? "\(num)" : (value * 1000).rounded() / 1000 == (value * 100).rounded() / 100 ? String(format: "%.2f", value) : String(format: "%.3f", value) }
}

// MARK: - Projects

public struct Project: Codable, Hashable, Sendable, Identifiable {
    public static let formatVersion = 1

    public var id: ID
    public var name: String
    /// The form it is written in.
    public var version: Int
    public var created: Date
    public var modified: Date
    public var media: [MediaItem]
    public var comps: [Comp]
    /// The composition that is exported (the first one).
    public var main: ID
    public var notes: String?
    /// Counts up for new ids.
    public var counter: Int
    /// What happened, newest last: who changed what.
    public var log: [LogLine]

    public struct LogLine: Codable, Hashable, Sendable {
        public var at: Date
        public var who: String
        public var what: String
        public init(at: Date = Date(), who: String, what: String) { self.at = at; self.who = who; self.what = what }
    }

    public init(id: ID, name: String, width: Int = 1920, height: Int = 1080, fps: Double = 30) {
        self.id = id
        self.name = name
        version = Project.formatVersion
        created = Date()
        modified = created
        media = []
        comps = [Comp(id: "main", name: "Main", width: width, height: height, fps: fps)]
        main = "main"
        counter = 0
        log = []
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, version, created, modified, media, comps, main, notes, counter, log }
    public init(from decoder: Decoder) throws {
        let f = try Fields<CodingKeys>(decoder)
        func opt<T: Decodable>(_ type: T.Type, _ k: CodingKeys) -> T? { f.opt(type, k) }
        self.init(id: opt(ID.self, .id) ?? "project", name: opt(String.self, .name) ?? "Untitled")
        // (`version` stays this one's: whatever a file was, it is written again the way it is done here.)
        created = opt(Date.self, .created) ?? Date()
        modified = opt(Date.self, .modified) ?? created
        media = try f.c.decodeIfPresent([MediaItem].self, forKey: .media) ?? []
        comps = try f.c.decodeIfPresent([Comp].self, forKey: .comps) ?? comps
        if comps.isEmpty { comps = [Comp(id: "main", name: "Main")] }
        let first = opt(ID.self, .main).flatMap { m in comps.firstIndex { $0.id == m } } ?? 0
        notes = opt(String.self, .notes)
        counter = opt(Int.self, .counter) ?? 0
        log = f.list(LogLine.self, .log)
        counter = Comp.putRight(&comps, media: &media, main: first, counter: counter, notes: f.notes)
        // (Only now: it may have got another id.)
        main = comps[first].id
    }

    public var mainComp: Comp {
        get { comps.first { $0.id == main } ?? comps[0] }
        set { if let i = comps.firstIndex(where: { $0.id == main }) { comps[i] = newValue } else { comps[0] = newValue } }
    }

    public func comp(_ id: ID?) -> Comp? { id.flatMap { i in comps.first { $0.id == i } } }
    public func item(_ id: ID?) -> MediaItem? { id.flatMap { i in media.first { $0.id == i } } }

    /// Changes a composition in place.
    public mutating func edit<R>(_ comp: ID, _ change: (inout Comp) throws -> R) rethrows -> R? {
        guard let i = comps.firstIndex(where: { $0.id == comp }) else { return nil }
        return try change(&comps[i])
    }

    /// A new short id: clips c1, c2…, effects e3…, media m4… One counter, so no two things share a number.
    public mutating func newID(_ prefix: String) -> ID {
        while true {
            counter += 1
            let id = "\(prefix)\(counter)"
            if !hasID(where: { $0 == id }) { return id }
        }
    }

    /// Many new ids at once. The project is looked through only once for them.
    public mutating func newIDs(_ prefix: String, _ n: Int) -> [ID] {
        guard n > 1 else { return n == 1 ? [newID(prefix)] : [] }
        var used: Set<ID> = []
        _ = hasID { used.insert($0); return false }
        return (0..<n).map { _ in
            repeat { counter += 1 } while used.contains("\(prefix)\(counter)")
            return "\(prefix)\(counter)"
        }
    }

    private func hasID(where isIt: (ID) -> Bool) -> Bool {
        media.contains { isIt($0.id) } || comps.contains { c in
            // (Also the file or composition of a clip that is missing: a new one with that id would play in it.)
            isIt(c.id) || c.markers.contains { isIt($0.id) } || c.clips.contains { k in
                isIt(k.id) || k.link.map(isIt) ?? false || k.media.map(isIt) ?? false || k.comp.map(isIt) ?? false || k.effects.contains { isIt($0.id) } || k.masks.contains { isIt($0.id) }
            }
        }
    }

    /// True when `inner` is, or plays, `outer` somewhere inside (nesting it there would never end).
    public func comp(_ inner: ID, contains outer: ID) -> Bool {
        var seen: Set<ID> = [], open = [inner]
        while let i = open.popLast() {
            if i == outer { return true }
            if seen.insert(i).inserted { open += comp(i)?.clips.compactMap(\.comp) ?? [] }
        }
        return false
    }

    /// The same, apart from what nobody sees: which ids were given out, the dates and the log.
    public func same(as o: Project) -> Bool {
        var x = self
        x.counter = o.counter; x.modified = o.modified; x.log = o.log
        return x == o
    }

    public mutating func note(_ who: String, _ what: String) {
        log.append(LogLine(who: who, what: String(what.prefix(400))))
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}

/// The names of the colors clips and markers can be tagged with.
public enum Palette {
    public static let names = ["violet", "ice", "green", "amber", "brick", "rose", "slate"]
}
