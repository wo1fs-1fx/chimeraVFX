import Foundation

/// A point, an offset or a size. x goes right, y goes down.
public struct Vec2: Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Vec2(0, 0)

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self).sane
        y = try c.decode(Double.self).sane
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x.tidy)
        try c.encode(y.tidy)
    }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, k: Double) -> Vec2 { Vec2(a.x * k, a.y * k) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public var length: Double { (x * x + y * y).squareRoot() }
}

public extension Double {
    /// Rounded to what is worth storing (six decimals), so files don't fill with 0.30000000000000004.
    var tidy: Double { rounded(to: 1e6) }

    /// The same for times. They keep nine decimals: the lengths of clips add up along the timeline, and their errors with them.
    var tidyTime: Double { rounded(to: 1e9) }

    private func rounded(to k: Double) -> Double {
        guard isFinite else { return 0 }
        // (Too large to have such decimals: it would only get other last digits, each time it is saved.)
        guard Swift.abs(self) * k < 9e15 else { return self }
        let r = (self * k).rounded() / k
        return r == 0 ? 0 : r
    }

    /// A time from a file. One like 1e30 becomes thirty years: counting its frames or samples would stop the program. (A little more than
    /// that stays, because clips there are moved along with others.)
    var asTime: Double { Swift.abs(self) < 2e9 ? self : (self < 0 ? -1e9 : 1e9) }

    /// A number from a file or an expression. With one like 1e300 the next step of any calculation is infinite, and the one after that isn't a number.
    var sane: Double { Swift.abs(self) < 1e12 ? self : (self > 0 ? 1e12 : (self < 0 ? -1e12 : 0)) }

    /// NaN becomes the lower end.
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(lo, self), hi) }

    /// Times closer than this are the same moment: files round them, people and agents often write three decimals, and moving clips adds to
    /// that. Without it a cut or a keyframe a hair after its frame would show one frame late. (The shortest frame lasts 0.0042 s.)
    static let sameTime = 0.00051

    /// The nearest whole number. Never stops the program: 0 for what isn't a number, a very large one for what is too large.
    var whole: Int { isNaN ? 0 : Int(rounded().clamped(-1e15, 1e15)) }

    /// A short decimal text: 12, 12.5, 0.333.
    var short: String {
        guard isFinite else { return "0" }
        let r = (self * 1000).rounded() / 1000
        if r == r.rounded(), Swift.abs(r) < 1e15 { return String(Int64(r)) }
        var s = String(format: "%.3f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }
}

/// A color: red, green, blue and alpha from 0 to 1, as they are shown on screen (gamma-encoded),
/// not multiplied by alpha. In files it is "#RRGGBB", or "#RRGGBBAA" when it is see-through.
public struct RGBA: Hashable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255, alpha)
    }

    public static let black = RGBA(0, 0, 0)
    public static let white = RGBA(1, 1, 1)
    public static let clear = RGBA(0, 0, 0, 0)

    /// "#RGB", "#RRGGBB", "#RRGGBBAA" (the # may be left out), "rgb(…)", "rgba(…)" or a color name.
    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hex = RGBA.names[t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")] {
            self.init(hex: hex)
            return
        }
        if t == "transparent" || t == "clear" || t == "none" { self = .clear; return }
        if t.hasPrefix("rgb"), let open = t.firstIndex(of: "("), let close = t.lastIndex(of: ")"), open < close {
            let parts = t[t.index(after: open)..<close].split(whereSeparator: { ", /".contains($0) }).compactMap { Double($0.replacingOccurrences(of: "%", with: "")) }
            guard parts.count >= 3 else { return nil }
            let k = parts[0...2].allSatisfy({ $0 <= 1 }) && t.contains(".") ? 1.0 : 255.0
            self.init(parts[0] / k, parts[1] / k, parts[2] / k, parts.count > 3 ? (parts[3] > 1 ? parts[3] / 100 : parts[3]) : 1)
            return
        }
        var h = t.hasPrefix("#") ? String(t.dropFirst()) : (t.hasPrefix("0x") ? String(t.dropFirst(2)) : t)
        if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        if h.count == 6 { self.init(hex: UInt32(v)) }
        else { self.init(hex: UInt32(v >> 8), alpha: Double(v & 0xFF) / 255) }
    }

    public var hex: String {
        func b(_ v: Double) -> Int { (v.clamped(0, 1) * 255).whole }
        let s = String(format: "#%02X%02X%02X", b(r), b(g), b(b_))
        return a >= 0.9985 ? s : s + String(format: "%02X", b(a))
    }

    private var b_: Double { b }

    public func opacity(_ k: Double) -> RGBA { RGBA(r, g, b, a * k) }

    static let names: [String: UInt32] = [
        "black": 0x000000, "white": 0xFFFFFF, "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0, "lightgray": 0xD3D3D3, "darkgray": 0x404040,
        "red": 0xFF0000, "crimson": 0xDC143C, "maroon": 0x800000, "orange": 0xFFA500, "coral": 0xFF7F50, "salmon": 0xFA8072, "gold": 0xFFD700,
        "yellow": 0xFFFF00, "amber": 0xFFBF00, "olive": 0x808000, "lime": 0x00FF00, "green": 0x00A651, "darkgreen": 0x006400, "mint": 0x98FFC8,
        "teal": 0x008080, "cyan": 0x00FFFF, "aqua": 0x00FFFF, "turquoise": 0x40E0D0, "sky": 0x87CEEB, "skyblue": 0x87CEEB, "blue": 0x0000FF,
        "royalblue": 0x4169E1, "navy": 0x000080, "indigo": 0x4B0082, "violet": 0x8F5CFF, "purple": 0x8000FF, "lavender": 0xE6E6FA, "magenta": 0xFF00FF,
        "fuchsia": 0xFF00FF, "pink": 0xFF69B4, "hotpink": 0xFF1493, "rose": 0xFF007F, "brown": 0x8B4513, "tan": 0xD2B48C, "beige": 0xF5F5DC, "cream": 0xFFFDD0, "ivory": 0xFFFFF0,
    ]
}

/// One corner of an outline, with its Bézier handles as offsets from the corner.
public struct PathPoint: Hashable, Sendable, Codable {
    public var p: Vec2
    public var into: Vec2
    public var out: Vec2

    public init(_ p: Vec2, into: Vec2 = .zero, out: Vec2 = .zero) { self.p = p; self.into = into; self.out = out }

    /// [x, y], or [x, y, inX, inY, outX, outY].
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var v: [Double] = []
        while !c.isAtEnd { v.append(try c.decode(Double.self).sane) }
        guard v.count >= 2 else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a path point needs x and y")) }
        p = Vec2(v[0], v[1])
        into = v.count >= 4 ? Vec2(v[2], v[3]) : .zero
        out = v.count >= 6 ? Vec2(v[4], v[5]) : .zero
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        for v in into == .zero && out == .zero ? [p.x, p.y] : [p.x, p.y, into.x, into.y, out.x, out.y] { try c.encode(v.tidy) }
    }
}

/// An outline drawn with Bézier curves: a mask or a shape. Coordinates are percent of the picture (0–100).
public struct Outline: Hashable, Sendable, Codable {
    public var closed: Bool
    public var points: [PathPoint]

    public init(_ points: [PathPoint], closed: Bool = true) { self.points = points; self.closed = closed }

    enum CodingKeys: String, CodingKey { case closed, points }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        closed = try c.decodeIfPresent(Bool.self, forKey: .closed) ?? true
        // Any object would do otherwise, and become an empty outline.
        points = try c.decode([PathPoint].self, forKey: .points)
    }
}

/// What a property or an effect setting holds.
public enum Value: Hashable, Sendable {
    case number(Double)
    case bool(Bool)
    case point(Vec2)
    case color(RGBA)
    case text(String)
    /// A tone curve: points from (0, 0) to (1, 1), left to right.
    case curve([Vec2])
    case outline(Outline)

    // MARK: Reading, leniently

    public var number: Double {
        switch self {
        case .number(let d): return d
        case .bool(let b): return b ? 1 : 0
        case .point(let p): return p.x
        case .text(let s): return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0
        default: return 0
        }
    }

    public var bool: Bool {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .text(let s): return ["true", "yes", "on", "1"].contains(s.lowercased())
        default: return false
        }
    }

    public var point: Vec2 {
        switch self {
        case .point(let p): return p
        case .number(let d): return Vec2(d, d)
        default: return .zero
        }
    }

    public var color: RGBA {
        switch self {
        case .color(let c): return c
        case .text(let s): return RGBA(s) ?? .white
        default: return .white
        }
    }

    public var text: String {
        switch self {
        case .text(let s): return s
        case .number(let d): return d.short
        case .bool(let b): return b ? "true" : "false"
        case .color(let c): return c.hex
        case .point(let p): return "\(p.x.short), \(p.y.short)"
        case .curve(let c): return c.map { "(\($0.x.short), \($0.y.short))" }.joined(separator: " ")
        case .outline(let o): return "\(o.points.count)-point outline"
        }
    }

    public var curve: [Vec2] {
        if case .curve(let c) = self { return c }
        return [Vec2(0, 0), Vec2(1, 1)]
    }

    public var outline: Outline {
        if case .outline(let o) = self { return o }
        return Outline([])
    }

    /// The numbers that can be animated (1 for a number, 2 for a point, 4 for a color), or nil for text and on/off.
    public var components: [Double]? {
        switch self {
        case .number(let d): return [d]
        case .point(let p): return [p.x, p.y]
        case .color(let c): return [c.r, c.g, c.b, c.a]
        default: return nil
        }
    }

    /// The same kind of value with other numbers.
    public func with(components c: [Double]) -> Value {
        switch self {
        case .number: return .number(c.first ?? 0)
        case .point: return .point(Vec2(c.first ?? 0, c.count > 1 ? c[1] : c.first ?? 0))
        case .color: return c.count >= 4 ? .color(RGBA(c[0], c[1], c[2], c[3])) : self
        default: return self
        }
    }

    /// Between two values: numbers, points, colors, curves and outlines blend; the rest switches at the end.
    public static func mix(_ a: Value, _ b: Value, _ k: Double) -> Value {
        switch (a, b) {
        case (.curve(let x), .curve(let y)) where x.count == y.count:
            return .curve(zip(x, y).map { $0 + ($1 - $0) * k })
        case (.outline(let x), .outline(let y)) where x.points.count == y.points.count:
            return .outline(Outline(zip(x.points, y.points).map { p, q in
                PathPoint(p.p + (q.p - p.p) * k, into: p.into + (q.into - p.into) * k, out: p.out + (q.out - p.out) * k)
            }, closed: k < 1 ? x.closed : y.closed))
        default:
            if let x = a.components, let y = b.components, x.count == y.count { return a.with(components: zip(x, y).map { $0 + ($1 - $0) * k }) }
            return k >= 1 ? b : a
        }
    }
}

extension Value: Codable {
    /// A text that looks like a color in a file, "#FF00AA", is kept as {"text": "#FF00AA"} so it stays a text.
    private struct Plain: Codable { let text: String }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d.sane) }
        // Only what is written exactly as colors are written here, so that a title "#facade" comes back letter by letter.
        else if let s = try? c.decode(String.self) { if Value.isHex(s), let x = RGBA(s), x.hex == s { self = .color(x) } else { self = .text(s) } }
        else if let p = try? c.decode([Double].self), p.count == 2 { self = .point(Vec2(p[0].sane, p[1].sane)) }
        else if let v = try? c.decode([Vec2].self) { self = .curve(v) }
        else if let p = try? c.decode(Plain.self) { self = .text(p.text) }
        else if let o = try? c.decode(Outline.self) { self = .outline(o) }
        else if let o = try? c.decode([String: Double].self), let x = o["x"], let y = o["y"] { self = .point(Vec2(x.sane, y.sane)) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a value") }
    }

    static func isHex(_ s: String) -> Bool {
        s.first == "#" && (s.count == 7 || s.count == 9) && s.dropFirst().allSatisfy(\.isHexDigit)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let d): try c.encode(JSON.number(d.tidy))
        case .bool(let b): try c.encode(b)
        case .point(let p): try c.encode(p)
        case .color(let x): try c.encode(x.hex)
        case .text(let s): if Value.isHex(s) { try c.encode(Plain(text: s)) } else { try c.encode(s) }
        case .curve(let v): try c.encode(v)
        case .outline(let o): try c.encode(o)
        }
    }

    public var json: JSON { JSON.from(self) }
}

extension Value: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
    public init(floatLiteral v: Double) { self = .number(v) }
    public init(integerLiteral v: Int) { self = .number(Double(v)) }
    public init(stringLiteral s: String) { self = Value.isHex(s) ? .color(RGBA(s)!) : .text(s) }
    public init(booleanLiteral b: Bool) { self = .bool(b) }
}
