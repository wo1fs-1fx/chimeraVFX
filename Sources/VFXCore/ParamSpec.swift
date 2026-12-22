import Foundation

private let littleWords: Set<String> = ["a", "an", "the", "of", "and", "or", "to", "in", "on", "at", "by", "for", "from", "with", "as", "per", "than", "into"]

/// Settings and their choices are named like titles: "Line Color" also where it says "Line color".
private func titled(_ s: String) -> String {
    var space = false
    guard s.utf8.contains(where: { c in defer { space = c == 32 }; return space && c > 96 && c < 123 }) else { return s }
    return s.split(separator: " ").enumerated().map { i, w in i > 0 && littleWords.contains(String(w)) ? String(w) : w.prefix(1).uppercased() + w.dropFirst() }.joined(separator: " ")
}

/// Describes one setting: a clip property (position, opacity…) or an effect's control. The inspector,
/// the agent commands, the shader uniforms and the docs are all made from these.
public struct ParamSpec: Identifiable, Sendable {
    public enum Kind: String, Sendable, Codable {
        case number, angle, point, color, toggle, choice, text, font, curve, outline
        /// A file: a .cube LUT.
        case lut
        /// A media item of the project (an image or a video), by id.
        case media
        /// A ChimeraFX look: its JSON.
        case look
    }

    public enum Unit: String, Sendable, Codable {
        case none = "", percent = "%", degrees = "°", seconds = "s", fps = "fps", hertz = "Hz", decibels = "dB", times = "×"
        /// Pixels of a 1080-line frame. The renderer scales them, so an effect looks the same at any size.
        case px = "px"
    }

    public struct Option: Sendable, Hashable {
        public let id: String
        public let name: String
        public init(_ id: String, _ name: String) { self.id = id; self.name = titled(name) }
    }

    /// Only shown when another setting has one of these values, or is a number away from 0.
    public struct Condition: Sendable, Hashable {
        public let param: String
        public let values: [String]
        /// For numbers: how far from 0 they have to be.
        public let over: Double?
        public init(param: String, values: [String] = [], over: Double? = nil) { self.param = param; self.values = values; self.over = over }

        public func holds(_ v: Value) -> Bool {
            guard let over else { return values.contains(v.text) }
            if case .point(let p) = v { return max(abs(p.x), abs(p.y)) > over }
            return abs(v.number) > over
        }
        /// In words, after "with": "mode soft or hard", "drift other than 0".
        public var words: String { over.map { $0 == 0 ? "\(param) other than 0" : "\(param) over \($0.short)" } ?? "\(param) \(values.joined(separator: " or "))" }
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let def: Value
    /// The values allowed.
    public let range: ClosedRange<Double>?
    /// The part of the range a slider covers (typing can go past it).
    public let slider: ClosedRange<Double>?
    public let unit: Unit
    public let options: [Option]
    public let help: String
    /// The section it is shown under.
    public var group: String
    public let integer: Bool
    public let animatable: Bool
    public var condition: Condition?
    /// A position: keyframes make a motion path.
    public var isPosition = false
    /// A width and height that can be locked together (scale).
    public var isLinked = false

    public init(id: String, name: String, kind: Kind, def: Value, range: ClosedRange<Double>? = nil, slider: ClosedRange<Double>? = nil, unit: Unit = .none,
                options: [Option] = [], help: String = "", group: String = "", integer: Bool = false, animatable: Bool = true) {
        self.id = id; self.name = titled(name); self.kind = kind; self.def = def; self.range = range; self.slider = slider ?? range; self.unit = unit
        self.options = options; self.help = help; self.group = group; self.integer = integer
        self.animatable = animatable && kind != .font && kind != .lut && kind != .media && kind != .look
    }

    // MARK: Short forms, for the effect library

    public static func number(_ id: String, _ name: String, _ def: Double, _ range: ClosedRange<Double>, _ unit: Unit = .none, _ help: String = "",
                              slider: ClosedRange<Double>? = nil) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .number, def: .number(def), range: range, slider: slider, unit: unit, help: help)
    }

    public static func integer(_ id: String, _ name: String, _ def: Int, _ range: ClosedRange<Int>, _ help: String = "", slider: ClosedRange<Double>? = nil) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .number, def: .number(Double(def)), range: Double(range.lowerBound)...Double(range.upperBound), slider: slider, help: help, integer: true)
    }

    /// 0–100 % unless told otherwise. Shaders get it divided by 100.
    public static func percent(_ id: String, _ name: String, _ def: Double, _ range: ClosedRange<Double> = 0...100, _ help: String = "", slider: ClosedRange<Double>? = nil) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .number, def: .number(def), range: range, slider: slider, unit: .percent, help: help)
    }

    /// Pixels of a 1080-line frame. Shaders get it in pixels of the picture they are drawing.
    public static func px(_ id: String, _ name: String, _ def: Double, _ range: ClosedRange<Double>, _ help: String = "", slider: ClosedRange<Double>? = nil) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .number, def: .number(def), range: range, slider: slider, unit: .px, help: help)
    }

    /// Degrees. Shaders get radians.
    public static func angle(_ id: String, _ name: String, _ def: Double, _ help: String = "", _ range: ClosedRange<Double> = -36000...36000) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .angle, def: .number(def), range: range, slider: -180...180, unit: .degrees, help: help)
    }

    /// A spot in the picture, in percent: (50, 50) is the middle. Shaders get 0…1. The viewer shows a handle for it.
    public static func spot(_ id: String, _ name: String, _ x: Double = 50, _ y: Double = 50, _ help: String = "") -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .point, def: .point(Vec2(x, y)), range: -1000...1000, slider: 0...100, unit: .percent, help: help)
    }

    public static func color(_ id: String, _ name: String, _ hex: String, _ help: String = "") -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .color, def: .color(RGBA(hex) ?? .white), help: help)
    }

    public static func toggle(_ id: String, _ name: String, _ def: Bool, _ help: String = "") -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .toggle, def: .bool(def), help: help)
    }

    /// Options as "id": "Name" pairs. Shaders get the index.
    public static func choice(_ id: String, _ name: String, _ def: String, _ options: [(String, String)], _ help: String = "") -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .choice, def: .text(def), options: options.map { Option($0.0, $0.1) }, help: help)
    }

    public static func text(_ id: String, _ name: String, _ def: String, _ help: String = "") -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .text, def: .text(def), help: help)
    }

    public static func curve(_ id: String, _ name: String, _ help: String = "", _ def: [Vec2] = [Vec2(0, 0), Vec2(1, 1)]) -> ParamSpec {
        ParamSpec(id: id, name: name, kind: .curve, def: .curve(def), help: help)
    }

    /// What effects do where the picture ends (0 clear, 1 stretch, 2 mirror, 3 tile: `fx.src(uv, p.edges)`).
    public static func edges(_ def: String = "mirror") -> ParamSpec {
        .choice("edges", "Edges", def, [("clear", "Clear"), ("stretch", "Stretch"), ("mirror", "Mirror"), ("tile", "Tile")], "What shows where the picture is pulled away from its edge")
    }

    public static func seed(_ def: Int = 1) -> ParamSpec { .integer("seed", "Variation", def, 0...9999, "Another random pattern") }

    // MARK: Modifiers

    public func `in`(_ group: String) -> ParamSpec { var s = self; s.group = group; return s }

    /// Shown only when `param` (a choice or an on/off setting) has one of `values`.
    public func when(_ param: String, _ values: String...) -> ParamSpec { var s = self; s.condition = Condition(param: param, values: values); return s }
    /// Shown only while the number `param` is away from 0 (further than `limit`): for settings that do nothing until another slider is moved.
    public func when(_ param: String, over limit: Double) -> ParamSpec { var s = self; s.condition = Condition(param: param, over: limit); return s }

    // MARK: Reading values

    /// A number inside the range, and a whole one where the setting wants that.
    private func lim(_ d: Double) -> Double {
        var x = d.sane
        if let r = range { x = x.clamped(r.lowerBound, r.upperBound) }
        return integer ? x.rounded() : x
    }

    /// The same value inside the range. Curves that go past their end (Overshoot, Elastic…) leave it on the way, and so can what a file says.
    public func limited(_ v: Value) -> Value {
        switch (kind, v) {
        case (.toggle, .bool), (.choice, .text), (.text, .text), (.font, .text), (.lut, .text), (.media, .text), (.look, .text), (.outline, .outline): return v
        default: return coerce(v) ?? v
        }
    }

    /// A value made right for this setting: the kind it needs, inside its range. nil when it can't be read.
    public func coerce(_ v: Value) -> Value? {
        switch kind {
        case .number, .angle:
            switch v {
            case .number(let d): return .number(lim(d))
            case .bool(let b): return .number(lim(b ? 1 : 0))
            case .point(let p): return .number(lim(p.x))
            case .text(let s): return ParamSpec.readNumber(s).map { .number(lim($0)) }
            default: return nil
            }
        case .point:
            switch v {
            case .point(let p): return .point(Vec2(lim(p.x), lim(p.y)))
            case .number(let d): return .point(Vec2(lim(d), isPosition ? lim(def.point.y) : lim(d)))
            case .text(let s):
                // (Percent of a frame whose size nobody knows here.)
                if isPosition, s.contains("%") { return nil }
                if let named = ParamSpec.namedSpot(s), !isPosition, unit == .percent, !isLinked { return .point(named) }
                let n = s.split(whereSeparator: { ", x×()[]".contains($0) }).compactMap { ParamSpec.readNumber(String($0)) }
                if n.count >= 2 { return .point(Vec2(lim(n[0]), lim(n[1]))) }
                if n.count == 1 { return .point(Vec2(lim(n[0]), lim(n[0]))) }
                return nil
            default: return nil
            }
        case .color:
            switch v {
            case .color(let c): return .color(RGBA(c.r.clamped(0, 1), c.g.clamped(0, 1), c.b.clamped(0, 1), c.a.clamped(0, 1)))
            case .text(let s): return RGBA(s).map { .color($0) }
            default: return nil
            }
        case .toggle:
            switch v {
            case .bool: return v
            case .number(let d): return .bool(d != 0)
            case .text(let s):
                let l = s.lowercased()
                if ["true", "yes", "on", "1"].contains(l) { return .bool(true) }
                if ["false", "no", "off", "0", ""].contains(l) { return .bool(false) }
                return nil
            default: return nil
            }
        case .choice:
            if case .number(let d) = v, d > -1, d < Double(options.count) { return .text(options[Int(d)].id) }
            let k = Easing.key(v.text)
            if let o = options.first(where: { Easing.key($0.id) == k || Easing.key($0.name) == k }) { return .text(o.id) }
            if let o = options.first(where: { !k.isEmpty && (Easing.key($0.name).hasPrefix(k) || Easing.key($0.id).hasPrefix(k)) }) { return .text(o.id) }
            return nil
        case .text, .font, .lut, .media, .look:
            return .text(v.text)
        case .curve:
            if case .curve(let c) = v { return .curve(c.map { Vec2($0.x.clamped(0, 1), $0.y.clamped(0, 1)) }.sorted { $0.x < $1.x }) }
            return nil
        case .outline:
            if case .outline = v { return v }
            if case .curve(let c) = v { return .outline(Outline(c.map { PathPoint($0) })) }
            return nil
        }
    }

    /// "120", "120%", "12px", "-90°", "0.5s".
    static func readNumber(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let d = Double(t) { return d }
        let head = t.prefix { $0.isNumber || ".-+eE".contains($0) }
        guard !head.isEmpty, t.dropFirst(head.count).allSatisfy({ $0.isLetter || "%°×\"' ".contains($0) }) else { return nil }
        return Double(head) ?? Double(head.filter { $0.isNumber || ".-+".contains($0) })
    }

    /// "center", "top left", "bottom"… in percent of the picture.
    public static func namedSpot(_ s: String) -> Vec2? {
        let k = s.lowercased()
        let words = Set(k.split(whereSeparator: { " -_".contains($0) }).map(String.init))
        guard !words.isEmpty, words.isSubset(of: ["center", "centre", "middle", "top", "bottom", "left", "right", "upper", "lower", "third"]) else { return nil }
        let x = words.contains("left") ? 0.0 : (words.contains("right") ? 100 : 50)
        let y = words.contains("top") || words.contains("upper") ? 0.0 : (words.contains("bottom") || words.contains("lower") ? 100 : 50)
        // "lower third"
        if words.contains("third") { return y == 50 ? nil : Vec2(x, y == 0 ? 100.0 / 6 : 500.0 / 6) }
        return Vec2(x, y)
    }

    /// The index of a choice.
    public func optionIndex(_ v: Value) -> Int { options.firstIndex { $0.id == v.text } ?? 0 }

    /// A value as people read it: "35 %", "Soft", "#B48EF7".
    public func describe(_ v: Value) -> String {
        switch kind {
        case .number, .angle: return v.number.short + (unit == .none ? "" : (unit == .degrees || unit == .times || unit == .percent ? unit.rawValue : " " + unit.rawValue))
        case .point:
            let p = v.point
            return isLinked && abs(p.x - p.y) < 1e-6 ? p.x.short + unit.rawValue : "\(p.x.short), \(p.y.short)" + (unit == .none ? "" : (unit == .percent ? "%" : " " + unit.rawValue))
        case .toggle: return v.bool ? "on" : "off"
        case .choice: return options.first { $0.id == v.text }?.name ?? v.text
        case .look, .lut: return (v.text as NSString).lastPathComponent.isEmpty ? "none" : (v.text.hasPrefix("{") ? "a look" : (v.text as NSString).lastPathComponent)
        default: return v.text
        }
    }
}

/// Settings worked out for one moment: what effects, generators and shapes are drawn from.
public struct ParamValues: Sendable, Hashable {
    public var values: [String: Value]
    public init(_ values: [String: Value] = [:]) { self.values = values }

    public subscript(_ id: String) -> Double { values[id]?.number ?? 0 }
    public func number(_ id: String, _ fallback: Double = 0) -> Double { values[id]?.number ?? fallback }
    public func bool(_ id: String) -> Bool { values[id]?.bool ?? false }
    public func point(_ id: String) -> Vec2 { values[id]?.point ?? .zero }
    public func color(_ id: String) -> RGBA { values[id]?.color ?? .white }
    public func text(_ id: String) -> String { values[id]?.text ?? "" }
    public func curve(_ id: String) -> [Vec2] { values[id]?.curve ?? [Vec2(0, 0), Vec2(1, 1)] }
    public func outline(_ id: String) -> Outline { values[id]?.outline ?? Outline([]) }
}
