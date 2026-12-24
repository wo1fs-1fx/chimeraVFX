import Foundation

/// Movement for a clip, written as ordinary keyframes that can be changed afterwards.
public struct MotionPreset: Sendable, Identifiable {
    public enum Group: String, Sendable, Codable, CaseIterable {
        /// How it arrives, how it leaves.
        case enter, leave
        /// A short accent in the middle: at the playhead.
        case emphasis
        /// Slow moves over the whole clip: push in, pan, drift.
        case camera
        /// Goes on for as long as the clip does (an expression).
        case loop

        public var name: String {
            switch self {
            case .enter: return "In"
            case .leave: return "Out"
            case .emphasis: return "Accent"
            case .camera: return "Camera"
            case .loop: return "Loop"
            }
        }
    }

    /// Camera moves and loops run through the whole clip; how long they take is the pace of each round.
    public var whole: Bool { group == .camera || group == .loop }

    /// What a preset knows when it is applied.
    public struct Context: Sendable {
        public let comp: Comp
        /// The clip's picture at 100 %, in composition pixels.
        public let size: Vec2
        /// Seconds it takes.
        public let duration: Double
        /// 1 as designed, 2 twice as strong.
        public let amount: Double
        /// Seconds into the clip, for accents.
        public let at: Double
        public init(comp: Comp, size: Vec2, duration: Double, amount: Double = 1, at: Double = 0) { self.comp = comp; self.size = size; self.duration = duration; self.amount = amount; self.at = at }
    }

    public let id: String
    public let name: String
    public let group: Group
    public let about: String
    public let tags: [String]
    /// The kinds of clip it works on.
    public let kinds: Set<ClipKind>
    public let duration: Double
    /// Whether another duration makes it any different: a push in takes as long as its clip, whatever it is told.
    public let timed: Bool
    /// What it stands still without.
    public let needs: Set<EffectNeed>
    public let apply: @Sendable (inout Clip, Context) -> Void

    public init(_ id: String, _ name: String, _ group: Group, about: String, tags: [String] = [], kinds: Set<ClipKind> = [.video, .image, .text, .shape, .solid, .comp], duration: Double = 0.6, timed: Bool = true,
                needs: Set<EffectNeed> = [], apply: @escaping @Sendable (inout Clip, Context) -> Void) {
        self.id = id; self.name = name; self.group = group; self.about = about; self.tags = tags; self.kinds = kinds; self.duration = duration; self.timed = timed; self.needs = needs; self.apply = apply
    }
}

/// A finished title: one or more clips, animated in and out.
public struct TitlePreset: Sendable, Identifiable {
    public enum Group: String, Sendable, Codable, CaseIterable {
        case title, lowerThird, caption, kinetic, credits, social

        public var name: String {
            switch self {
            case .title: return "Titles"
            case .lowerThird: return "Lower Thirds"
            case .caption: return "Captions"
            case .kinetic: return "Kinetic"
            case .credits: return "Credits"
            case .social: return "Social"
            }
        }
    }

    /// A line people type: "Name", "Role".
    public struct Field: Sendable, Hashable {
        public let name: String
        public let example: String
        public init(_ name: String, _ example: String) { self.name = name; self.example = example }
    }

    public struct Context: Sendable {
        public let comp: Comp
        public let start: Double
        public let duration: Double
        /// The main color, when the user wants another.
        public let color: RGBA?
        /// (A title is made of whole frames, as it will lie on the timeline: moves at its end are worked out from its length.)
        public init(comp: Comp, start: Double, duration: Double, color: RGBA? = nil) {
            self.comp = comp; self.start = comp.snapToFrame(start); self.duration = max(comp.frame, comp.snapToFrame(duration)); self.color = color
        }
    }

    public let id: String
    public let name: String
    public let group: Group
    public let about: String
    public let tags: [String]
    public let fields: [Field]
    public let duration: Double
    /// Makes the clips. Lanes count from 1 (the lowest one of the title); ids are "1", "2"… and are replaced when the title is placed, also in parents and mattes.
    public let build: @Sendable (_ texts: [String], Context) -> [Clip]

    public init(_ id: String, _ name: String, _ group: Group, about: String, tags: [String] = [], fields: [Field], duration: Double = 4, build: @escaping @Sendable ([String], Context) -> [Clip]) {
        self.id = id; self.name = name; self.group = group; self.about = about; self.tags = tags; self.fields = fields; self.duration = duration; self.build = build
    }
}

/// Several effects that make one look together.
public struct EffectStack: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let about: String
    public let tags: [String]
    public let effects: [(type: String, params: [String: Value])]
    /// What each of them is called, where the person who saved them gave it a name.
    public let names: [String?]
    public init(_ id: String, _ name: String, about: String, tags: [String] = [], _ effects: [(type: String, params: [String: Value])], names: [String?] = []) {
        self.id = id; self.name = name; self.about = about; self.tags = tags; self.effects = effects
        self.names = effects.indices.map { names.indices.contains($0) ? names[$0] : nil }
    }
    /// What it is made of: "VHS Tape · Vignette · CRT Screen".
    public var parts: String { effects.compactMap { EffectRegistry.shared[$0.type]?.name }.joined(separator: " · ") }
}

/// Everything ready-made. Filled at startup by EditEffects.
public final class PresetRegistry: @unchecked Sendable {
    public static let shared = PresetRegistry()
    private let lock = NSLock()
    private var m: [MotionPreset] = [], t: [TitlePreset] = [], s: [EffectStack] = [], own: [EffectStack] = []

    public func register(motions: [MotionPreset], titles: [TitlePreset], stacks: [EffectStack]) { lock.lock(); m = motions; t = titles; s = stacks; lock.unlock() }
    public var motions: [MotionPreset] { lock.lock(); defer { lock.unlock() }; return m }
    public var titles: [TitlePreset] { lock.lock(); defer { lock.unlock() }; return t }
    /// The person's own come first.
    public var stacks: [EffectStack] { lock.lock(); defer { lock.unlock() }; return own + s }
    public func keep(own list: [EffectStack]) { lock.lock(); own = list; lock.unlock(); NotificationCenter.default.post(name: EffectRegistry.changed, object: nil) }

    public func motion(_ q: String) -> MotionPreset? { PresetRegistry.pick(q, motions, \.id, \.name) }
    public func title(_ q: String) -> TitlePreset? { PresetRegistry.pick(q, titles, \.id, \.name) }
    public func stack(_ q: String) -> EffectStack? { PresetRegistry.pick(q, stacks, \.id, \.name) }

    private static func pick<T>(_ q: String, _ list: [T], _ id: KeyPath<T, String>, _ name: KeyPath<T, String>) -> T? {
        let k = Easing.key(q)
        guard !k.isEmpty else { return nil }
        return list.first { Easing.key($0[keyPath: id]) == k || Easing.key($0[keyPath: name]) == k }
            ?? list.filter { Easing.key($0[keyPath: name]).contains(k) }.min { $0[keyPath: name].count < $1[keyPath: name].count }
    }
}
