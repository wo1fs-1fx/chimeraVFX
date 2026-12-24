import EditCore
import Foundation

/// A direction in words: "left", "from the right", "bottom to top", "vertical", "out". Settings that are an angle or a choice of sides read it,
/// and names carry one: "slideLeft", "wipe up", "iris out", "fadeInUp".
struct Way: Equatable {
    enum Lead { case from, to }

    /// To the right and down, each -1, 0 or 1.
    var side: Vec2?
    /// Whether that is where something comes from or where it goes; "left" alone can be both.
    var lead: Lead?
    /// Up and down are ways to go, top and bottom are places.
    var goes = false
    /// "horizontal" or, with false, "vertical".
    var level: Bool?
    /// "in" and "open" or, with false, "out" and "close".
    var opens: Bool?

    private static let left = Vec2(-1, 0), right = Vec2(1, 0), up = Vec2(0, -1), down = Vec2(0, 1)
    private static let moves: [String: Vec2] = ["up": up, "upward": up, "upwards": up, "down": down, "downward": down, "downwards": down, "leftward": left, "leftwards": left, "rightward": right, "rightwards": right]
    private static let places: [String: Vec2] = [
        "left": left, "right": right, "top": up, "above": up, "upper": up, "bottom": down, "below": down, "lower": down, "underneath": down,
        "tl": left + up, "topleft": left + up, "tr": right + up, "topright": right + up, "bl": left + down, "bottomleft": left + down, "br": right + down, "bottomright": right + down, "diagonal": right + down, "diagonally": right + down,
    ]
    private static let lines = ["horizontal": true, "horizontally": true, "sideways": true, "vertical": false, "vertically": false, "upright": false]
    private static let doors = ["in": true, "open": true, "opens": true, "opening": true, "inward": true, "inwards": true, "enter": true, "enters": true, "arrive": true,
                                "out": false, "close": false, "closes": false, "closing": false, "outward": false, "outwards": false, "exit": false, "exits": false, "leave": false, "leaves": false]
    private static let leads: [String: Lead] = ["from": .from, "to": .to, "towards": .to, "toward": .to]
    /// What a setting for a direction may be called, whatever the effect calls it.
    static let names: Set<String> = ["direction", "dir", "way", "angle", "from", "to", "towards", "toward", "side", "orientation", "heading", "axis"]

    // MARK: Reading

    /// The words of a name, also those of "wipeleft" and "fadeblack".
    static func words(_ name: String) -> [String] {
        let ends = ["left", "right", "horizontal", "vertical", "bottom", "top", "down", "up", "open", "close", "black", "white", "out", "in", "tl", "tr", "bl", "br"]
        func split(_ w: String) -> [String] {
            guard moves[w] == nil, places[w] == nil, lines[w] == nil, doors[w] == nil, let e = ends.first(where: { w.hasSuffix($0) && w.count >= $0.count + 4 }) else { return [w] }
            return split(String(w.dropLast(e.count))) + [e]
        }
        return Op.words(name).flatMap(split)
    }

    /// Picks a direction out of the words of a name. The rest is what the name is about.
    static func take(_ words: [String]) -> (rest: [String], way: Way?) {
        var rest: [String] = [], way = Way(), spots: [(at: Vec2, lead: Lead?, goes: Bool)] = [], i = 0
        /// A side, or the corner that two words name, and how many words that took.
        func spot(_ i: Int) -> (at: Vec2, words: Int)? {
            func one(_ i: Int) -> Vec2? { words.indices.contains(i) ? places[words[i]] ?? moves[words[i]] : nil }
            guard let a = one(i) else { return nil }
            if let b = one(i + 1), abs(a.x) + abs(a.y) == 1, abs(b.x) + abs(b.y) == 1, (a.x == 0) != (b.x == 0) { return (a + b, 2) }
            return (a, 1)
        }
        while i < words.count {
            let lead = leads[words[i]], at = lead == nil ? i : words.indices.contains(i + 1) && words[i + 1] == "the" ? i + 2 : i + 1
            if let s = spot(at) {
                spots.append((s.at, lead, moves[words[at]] != nil))
                i = at + s.words
                while i < words.count, ["side", "corner", "edge", "hand"].contains(words[i]) { i += 1 }
                continue
            }
            if let l = lines[words[i]] { way.level = l } else if let o = doors[words[i]] { way.opens = o } else { rest.append(words[i]) }
            i += 1
        }
        if let a = spots.first, let b = spots.last {
            (way.side, way.lead, way.goes) = (a.at, a.lead, a.goes)
            // "left to right", "bottom-up"
            if b.at != a.at { way.lead = .from }
            // What comes in "left" comes from there, what goes out "left" goes there. "In up" is on its way up.
            if way.lead == nil, !way.goes, let o = way.opens { way.lead = o ? .from : .to }
        }
        return (rest, way == Way() ? nil : way)
    }

    /// A value that is a direction and nothing else: "left", "from the top", "bottom right".
    static func read(_ s: String) -> Way? {
        let (rest, way) = take(Op.words(s))
        return Set(rest).isSubset(of: ["the", "side", "direction", "moving", "going", "and"]) ? way : nil
    }

    // MARK: What settings make of it

    /// Where it goes, and where it comes from or stands.
    var going: Vec2? { side.map { lead == .from ? -$0 : $0 } }
    var standing: Vec2? { side.map { lead == .to ? -$0 : $0 } }

    /// What a setting has to be for this direction; nothing when it isn't about one.
    func value(_ s: ParamSpec) -> JSON? {
        switch s.kind {
        case .angle, .number: return degrees(s).map { .number($0) }
        case .choice: return option(s).map { .string($0) }
        default: return nil
        }
    }

    /// The settings of an effect that send it this way: at most one for the side and one for in or out.
    func values(_ d: EffectDef) -> [(spec: ParamSpec, value: JSON)] {
        var out: [(spec: ParamSpec, value: JSON)] = []
        var door = Way(), line = self
        (door.opens, line.opens) = (opens, nil)
        // A choice of sides says it better than an angle, and an angle better than "level or upright".
        let sides = d.params.filter { $0.kind == .choice && $0.options.contains { ["left", "right", "up", "down", "top", "bottom", "below"].contains($0.id) } }
        if line != Way(), let s = (sides + d.params.filter { $0.kind == .angle } + d.params.filter { $0.kind == .choice }).first(where: { line.value($0) != nil }), let v = line.value(s) { out.append((s, v)) }
        if opens != nil, let s = d.params.first(where: { s in s.kind == .choice && !out.contains { $0.spec.id == s.id } && door.value(s) != nil }), let v = door.value(s) { out.append((s, v)) }
        return out
    }

    private func option(_ s: ParamSpec) -> String? {
        let ids = s.options.map(\.id)
        func first(_ names: [String]) -> String? { names.first(where: ids.contains) }
        if let v = Way.stands(s) ? standing : going {
            let across = v.x < 0 ? ["left"] : v.x > 0 ? ["right"] : [], along = v.y < 0 ? ["up", "top", "above"] : v.y > 0 ? ["down", "bottom", "below"] : []
            if let o = first(across + along) { return o }
        }
        if let l = level ?? side.flatMap({ $0.y == 0 ? true : $0.x == 0 ? false : nil }), let o = first(l ? ["level", "horizontal", "sideways", "sides", "side", "leftRight"] : ["upright", "vertical", "over", "hatch", "topBottom"]) { return o }
        return opens.flatMap { first($0 ? ["in", "open", "cover"] : ["out", "close", "uncover"]) }
    }

    /// Angles that are a direction say in their help what the numbers mean: "0 right, 90 down", "-90 is above". Without that, 0 is right and 90 is down.
    private func degrees(_ s: ParamSpec) -> Double? {
        // (What is turned “the other way” below 0 goes nowhere.)
        let h = s.help.lowercased().replacingOccurrences(of: "the other way", with: "")
        guard s.unit == .degrees, ["angle", "direction", "light", "drift", "position"].contains(s.id), !h.contains("clock") else { return nil }
        let told = Way.told(h)
        guard !told.isEmpty || ["where", "way", "direction"].contains(where: h.contains) else { return nil }
        if let level {
            let flat = told.first { Way.flat.contains($0.word) }?.angle, tall = told.first { Way.tall.contains($0.word) }?.angle
            return level ? flat ?? (tall == 0 ? 90 : 0) : tall ?? (flat == 90 ? 0 : 90)
        }
        return (Way.stands(s) ? standing : going).flatMap { Way.degrees(Way.usual($0), s) }
    }

    private static func usual(_ v: Vec2) -> Double { atan2(v.y, v.x) * 180 / .pi }

    /// What an angle of a setting has to be for one that counts from the right and on downwards.
    static func degrees(_ usual: Double, _ s: ParamSpec) -> Double? {
        func turned(_ a: Double) -> Double { let r = a.truncatingRemainder(dividingBy: 360); return (r > 180 ? r - 360 : r <= -180 ? r + 360 : r).rounded() }
        let sides = told(s.help.lowercased()).compactMap { t in (places[t.word] ?? moves[t.word]).map { (angle: t.angle, usual: Way.usual($0)) } }
        // Some count from another side, and some the other way round.
        for sign in [1.0, -1] {
            let off = sides.map { turned($0.angle - sign * $0.usual) }
            if Set(off).count < 2 { return turned(sign * usual + (off.first ?? 0)) }
        }
        return nil
    }

    /// Whether a setting says where something is (a lamp, the side a fire starts at) and not where it goes.
    private static func stands(_ s: ParamSpec) -> Bool {
        s.kind == .choice ? ["from", "hinge", "corners", "side", "edge", "start"].contains(s.id) : s.id == "light" || ["comes from", "comes in", "stands", "starts"].contains(where: s.help.lowercased().contains)
    }

    /// What degrees mean for people: "to the left", "from the upper right".
    func said(_ s: ParamSpec) -> String? {
        guard s.unit == .degrees, let v = Way.stands(s) ? standing : going else { return nil }
        let across = v.x < 0 ? "left" : v.x > 0 ? "right" : "", along = v.y < 0 ? "top" : v.y > 0 ? "bottom" : ""
        return "\(Way.stands(s) ? "from" : "to") the \(across.isEmpty || along.isEmpty ? across + along : (v.y < 0 ? "upper " : "lower ") + across)"
    }

    private static let flat: Set<String> = ["flat", "sideways", "horizontal", "across"], tall: Set<String> = ["upright", "vertical"]
    private static let named = try? NSRegularExpression(pattern: #"(-?\d+)(?: (?!(?:from|and|or)\b)\w+){0,3}? (right|left|up|down|above|below|top|bottom|flat|sideways|horizontal|across|upright|vertical)\b(?! and| or)"#)

    /// What a help text says about its numbers: "0 right, 90 is straight down" is right for 0 and down for 90.
    static func told(_ help: String) -> [(angle: Double, word: String)] {
        guard let named else { return [] }
        return named.matches(in: help, range: NSRange(help.startIndex..., in: help)).compactMap { m in
            guard let n = Range(m.range(at: 1), in: help).flatMap({ Double(help[$0]) }), let w = Range(m.range(at: 2), in: help) else { return nil }
            return (n, String(help[w]))
        }
    }
}
