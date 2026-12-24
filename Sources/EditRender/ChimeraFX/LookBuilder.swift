import EditCore
import Foundation

/// Grades in plain words, for agents and scripts: {"name": "Evening", "exposure": -10, "temperature": 25, "shadowColor": "teal", "grain": 20}.
extension ChimeraFX {
    /// One thing a simple description can say.
    public struct Ingredient: Sendable {
        public let key: String
        /// nil for words and colors.
        public let range: ClosedRange<Double>?
        public let help: String
        /// Other names for it that people try.
        let also: [String]
        /// The tools that do it: their type, their stage when it isn't the usual one, and settings from a number between −1 and 1.
        let make: @Sendable (Double) -> [(String, JSON)]

        init(_ key: String, _ range: ClosedRange<Double>? = 0...100, _ help: String, also: [String] = [], _ make: @escaping @Sendable (Double) -> [(String, JSON)] = { _ in [] }) {
            self.key = key; self.range = range; self.help = help; self.also = also; self.make = make
        }
    }

    private static func n(_ d: Double) -> JSON { .number(d.tidy) }
    private static let regions = [("shadows", "shadow"), ("midtones", "midtone"), ("highlights", "highlight")]
    private static func word(_ s: String) -> String { Easing.key(s).replacingOccurrences(of: "colour", with: "color") }

    /// Everything `build(from:)` understands. All of it is optional; 0 changes nothing.
    public static let ingredients: [Ingredient] = [
        Ingredient("name", nil, "What the look is called", also: ["title"]),
        Ingredient("category", nil, "Where it is listed"),
        Ingredient("base", nil, "A look to start from, by name; what is given here is changed on it", also: ["look", "from", "preset"]),
        Ingredient("strength", 0...100, "How much of the whole look shows"),
        // Light
        Ingredient("exposure", -100...100, "Darker or brighter; 50 is one stop", also: ["brightness", "exposureValue"]) { [("exposure", ["stops": n($0 * 2)])] },
        Ingredient("contrast", -100...100, "Flatter or harder") { [("contrast", ["amount": n($0 * 0.8)])] },
        Ingredient("blacks", -100...100, "Deeper or lifted blacks", also: ["black"]) { [("threeWay", ["shadowsLevel": n($0 * 0.6)])] },
        Ingredient("shadows", -100...100, "Darker or lighter shadows"),
        Ingredient("midtones", -100...100, "Darker or lighter middle tones", also: ["mids", "gamma"]) { [("threeWay", ["midtonesLevel": n($0 * 0.6)])] },
        Ingredient("highlights", -100...100, "Darker or brighter highlights"),
        Ingredient("whites", -100...100, "Lower or brighter whites", also: ["white"]) { [("threeWay", ["highlightsLevel": n($0 * 0.6)])] },
        Ingredient("fade", 0...100, "Milky blacks, like a print left in the sun", also: ["matte", "lift"]) { [("fade", ["lift": n($0 * 0.3)])] },
        // Color
        Ingredient("temperature", -100...100, "Cooler (blue) or warmer (orange)", also: ["temp", "warmth", "whiteBalance"]) { [("warmCool", ["temperature": n($0 * 100)])] },
        Ingredient("tint", -100...100, "Greener or more magenta") { [("warmCool", ["tint": n($0 * 100)])] },
        Ingredient("saturation", -100...100, "Less or more color; −100 is black and white") { [("saturation", ["saturation": n(1 + $0)])] },
        Ingredient("vibrance", -100...100, "The same for dull colors, and careful with skin") { [("saturation", ["vibrance": n($0)])] },
        Ingredient("shadowColor", nil, "A color for the shadows: “teal”, “#1D4A5A”", also: ["shadowsColor", "shadowTint"]),
        Ingredient("shadowAmount", 0...100, "How much of it (40)", also: ["shadowColorAmount"]),
        Ingredient("midtoneColor", nil, "A color for the middle tones", also: ["midtonesColor", "midColor", "midtoneTint"]),
        Ingredient("midtoneAmount", 0...100, "How much of it (40)", also: ["midtoneColorAmount"]),
        Ingredient("highlightColor", nil, "A color for the highlights", also: ["highlightsColor", "highlightTint"]),
        Ingredient("highlightAmount", 0...100, "How much of it (40)", also: ["highlightColorAmount"]),
        Ingredient("tealOrange", 0...100, "Cool shadows against warm skin", also: ["tealAndOrange", "orangeTeal"]) { [("tealOrange", ["amount": n($0)])] },
        Ingredient("bleach", 0...100, "Hard, silvery, little color", also: ["bleachBypass"]) { [("bleachBypass", ["amount": n($0)])] },
        Ingredient("blackAndWhite", nil, "true, how much, or a color filter: neutral, red, orange, yellow, green, blue", also: ["blackWhite", "bw", "monochrome", "grayscale", "greyscale"]),
        Ingredient("sepia", 0...100, "Brown and cream") { [("blackWhite", ["amount": n($0)]), ("duotone", ["shadowColor": "#1E130C", "highlightColor": "#F6E7CC", "useMid": true, "midColor": "#A2846A", "amount": n($0)])] },
        Ingredient("film", nil, "A kind of film: neutral, tungsten500, daylight50, portrait400, slide100, cineTeal, crossProcess, vintage70s", also: ["filmStock", "stock"]),
        Ingredient("print", nil, "A kind of cinema print: standard, warm, cool, highContrast, lowContrast, bleach", also: ["filmPrint"]),
        Ingredient("lut", nil, "One of ChimeraFX's own tables: teal-dusk, golden-hour, dense-print, rose-haze…"),
        // Light in the lens
        Ingredient("halation", 0...100, "A red rim around bright edges") { [("halation", ["intensity": n($0)])] },
        Ingredient("glow", 0...100, "Lights that bloom", also: ["bloom"]) { [("glow", ["intensity": n($0 * 1.5)])] },
        Ingredient("mist", 0...100, "A soft filter over the lens", also: ["diffusion", "softness", "haze"]) { [("diffusion", ["strength": n($0)])] },
        Ingredient("fog", 0...100, "Gray air between the camera and the scene") { [("fog", ["amount": n($0 * 0.8)])] },
        Ingredient("stars", 0...100, "Points of light grow rays", also: ["starFilter", "glints"]) { [("starFilter", ["intensity": n($0 * 1.5)])] },
        Ingredient("lightLeak", 0...100, "Orange light from the side", also: ["leak"]) { [("lightLeak", ["intensity": n($0 * 1.5)])] },
        Ingredient("vignette", -100...100, "Darker corners, or lighter ones below 0") { [("vignette", ["amount": n($0 * -2.5)])] },
        // Texture
        Ingredient("grain", 0...100, "Film grain", also: ["filmGrain", "noise"]) { [("grain", ["amount": n($0)])] },
        Ingredient("grainSize", 0...100, "How coarse it is (18)") { [("grain", ["size": n(0.5 + $0 * 5.5)])] },
        Ingredient("sharpness", 0...100, "Crisper edges", also: ["sharpen", "sharpening"]) { [("sharpen", ["amount": n($0 * 1.5)])] },
        Ingredient("clarity", -100...100, "Softer or stronger relief", also: ["structure"]) { [("clarity", ["amount": n($0)])] },
        Ingredient("skinSmooth", 0...100, "Smoother skin; everything else stays sharp", also: ["skin", "skinSmoothing"]) { [("skinSmooth", ["amount": n($0)])] },
        Ingredient("softEdges", 0...100, "Blurred corners, like an old lens", also: ["edgeSoftness", "edgeBlur"]) { [("edgeSoftness", ["amount": n($0 * 0.03)])] },
        Ingredient("fringing", 0...100, "Colored edges toward the corners", also: ["chromaticAberration", "rgbSplit"]) { [("chromaticAberration", ["amount": n($0)])] },
        Ingredient("distortion", -100...100, "Pincushion or barrel", also: ["lensDistortion"]) { [("lensDistortion", ["amount": n($0)])] },
        Ingredient("letterbox", nil, "Black bars for a wide format: 2.39, 2.35, 2, 1.85", also: ["bars", "aspect"]),
    ]

    /// How much of an amount a look has, as `build(from:)` counts it when it changes that look.
    public static func amount(of name: String, in look: JSON) -> Double {
        let k = word(name)
        if k == "shadows" || k == "highlights" { return (look["passes"]?.array?.first?["tools"]?.array?.lazy.compactMap(lifted).first).map { (k == "shadows" ? $0.shadows : $0.highlights) * 100 } ?? 0 }
        guard let i = ingredients.first(where: { Easing.key($0.key) == k || $0.also.contains { Easing.key($0) == k } }), let (type, most) = i.make(1).first,
              let (setting, top) = (most.object ?? [:]).first(where: { $0.value.double != nil }), let tool = look["passes"]?.array?.first?["tools"]?.array?.first(where: { $0["type"]?.text == type && $0["enabled"]?.bool != false }) else { return 0 }
        let none = i.make(0).first?.1[setting]?.double ?? 0, now = tool["params"]?[setting]?.double ?? none, all = (top.double ?? 0) - none
        return all == 0 ? 0 : (now - none) / all * 100
    }

    /// A look from a simple description. Amounts go from 0 to 100, or −100 to 100 where there are two directions. Colors are names or hex.
    public static func build(from j: JSON) throws -> String {
        guard var given = j.object else { throw CommandError("Describe a look as an object, like {\"exposure\": 10, \"temperature\": 20, \"grain\": 25}. It can have: \(ingredients.map(\.key).joined(separator: ", ")).") }
        // {"shadows": {"color": "teal", "amount": 30, "level": -10}} says the same as three keys.
        for (part, one) in regions {
            guard let o = given[part]?.object else { continue }
            given[part] = nil
            for (k, v) in o {
                switch word(k) {
                case "color", "tint": given[one + "Color"] = v
                case "amount", "strength": given[one + "Amount"] = v
                case "level", "value", "brightness": given[part] = v
                default: throw CommandError("“\(part)” can have a color, an amount and a level, not “\(k)”.")
                }
            }
        }
        // 20, "20" and "20%" are the same.
        func number(_ v: JSON) -> Double? {
            let d = v.double ?? v.text.flatMap { Double($0.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) }
            return d.flatMap { $0.isFinite ? $0 : nil }
        }
        var words: [String: JSON] = [:], amounts: [(item: Ingredient, value: Double)] = []
        for (key, value) in given.sorted(by: { $0.key < $1.key }) where !value.isNull {
            let k = word(key)
            guard let item = ingredients.first(where: { Easing.key($0.key) == k || $0.also.contains { Easing.key($0) == k } }) else {
                let near = ingredients.map { ($0.key, Slug.distance(Easing.key($0.key), k)) }.min { $0.1 < $1.1 }
                throw CommandError("A look has no “\(key)”.\(near.map { $0.1 <= 3 ? " Did you mean “\($0.0)”?" : "" } ?? "") It can have: \(ingredients.map(\.key).joined(separator: ", ")). For anything else, write the look itself (format chimerafx.look).")
            }
            guard let r = item.range else { words[item.key] = value; continue }
            guard let v = number(value) ?? value.bool.map({ $0 ? 50 : 0 }) else {
                throw CommandError("“\(item.key)” is a number from \(r.lowerBound.short) to \(r.upperBound.short), not \(value.string()).")
            }
            amounts.append((item, v.clamped(r.lowerBound, r.upperBound) / 100))
        }

        var tools: [(type: String, params: [String: JSON])] = []
        func add(_ type: String, _ params: JSON) {
            if let i = tools.firstIndex(where: { $0.type == type }) { tools[i].params.merge(params.object ?? [:]) { $1 } } else { tools.append((type, params.object ?? [:])) }
        }
        func amount(_ key: String) -> Double? { amounts.first { $0.item.key == key }?.value }
        for i in ingredients { if let v = amount(i.key) { for (type, params) in i.make(v) { add(type, params) } } }

        if let c = tones(shadows: amount("shadows") ?? 0, highlights: amount("highlights") ?? 0) { add("curves", ["curve": ["master": c]]) }
        for (part, one) in regions {
            guard let w = words[one + "Color"] else {
                if amount(one + "Amount") != nil { throw CommandError("“\(one)Amount” says how much of “\(one)Color” there is: give that color too.") }
                continue
            }
            guard let text = w.text, let c = RGBA(text) else { throw CommandError("“\(one)Color” is a color like “teal” or “#1D4A5A”, not \(w.string()).") }
            guard let hue = hue(c) else { continue }
            add("threeWay", .object([part: ["angle": n(hue), "amount": n(amount(one + "Amount") ?? 0.4)]]))
        }
        for (key, type, setting) in [("film", "filmStock", "stock"), ("print", "filmPrint", "print"), ("blackAndWhite", "blackWhite", "filter")] {
            guard let w = words[key] else { continue }
            if type == "blackWhite", let v = w.bool.map({ $0 ? 100 : 0 }) ?? number(w) { add(type, ["amount": n(v.clamped(0, 100) / 100)]); continue }
            if w.bool == false { continue }
            // Also as the line about a look calls it: “Fine Daylight 50D 60%”.
            let said = w.text ?? "", part = said.range(of: #"\d+(\.\d+)?\s*%$"#, options: .regularExpression), share = part.flatMap { number(.string(String(said[$0]))) }
            let known = try options(type, setting), names = try options(type, setting, "names"), wanted = Easing.key(String(said[..<(part?.lowerBound ?? said.endIndex)]))
            guard let o = known.first(where: { Easing.key($0) == wanted }) ?? zip(known, names).first(where: { Easing.key($1) == wanted })?.0 else { throw CommandError("“\(key)” is one of \(known.filter { $0 != "custom" }.joined(separator: ", ")), not \(w.string()).") }
            add(type, .object([setting: .string(o)]))
            if let share { add(type, .object([type == "blackWhite" ? "amount" : "strength": n(share.clamped(0, 100) / 100)])) }
        }
        if let w = words["lut"] {
            let known = try options("lut", "lut"), wanted = Easing.key(w.text ?? "")
            guard let o = known.first(where: { Easing.key($0) == wanted }) else { throw CommandError("“lut” is one of \(known.joined(separator: ", ")), not \(w.string()). A LUT from a .cube file becomes a look of its own when it is imported.") }
            add("lut", ["lut": .string(o)])
        }
        if let w = words["letterbox"]?.text {
            // “2.39”, “2.39:1” and “16:9”.
            let sides = w.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            let k = sides.count == 2 && sides[1] > 0 ? sides[0] / sides[1] : sides.count == 1 ? sides[0] : 0
            guard k >= 1, k <= 4 else { throw CommandError("“letterbox” is a format like 2.39 or 16:9, not “\(w)”.") }
            add("letterbox", ["aspect": "custom", "custom": n(k)])
        }

        var look: JSON = ["format": "chimerafx.look", "version": 2, "name": "New Look", "passes": [["id": "p1", "name": "Base", "tools": []]]]
        if let b = words["base"] { look = try JSON.parse(b.object != nil ? validate(b.string()) : LookStore.shared.get(b.text ?? "").json) }
        guard var top = look.object, var passes = top["passes"]?.array, var first = passes.first?.object else { throw CommandError("The look to start from has no passes.") }
        var list = first["tools"]?.array ?? []
        // The curve that shadows and highlights made before is made anew for both of them.
        if amount("shadows") != nil || amount("highlights") != nil, let i = list.firstIndex(where: { lifted($0) != nil }), let was = lifted(list[i]), var old = list[i].object {
            tools.removeAll { $0.type == "curves" }
            if let c = tones(shadows: amount("shadows") ?? was.shadows, highlights: amount("highlights") ?? was.highlights) { old["params"] = ["curve": ["master": c]]; list[i] = .object(old) } else { list.remove(at: i) }
        }
        for t in tools {
            // On a base, what is said here replaces what the base says about it. A curve that was drawn is a shape, not an amount: this one comes on top.
            if t.type != "curves", let i = list.firstIndex(where: { $0["type"]?.text == t.type }), var old = list[i].object {
                old["params"] = .object((old["params"]?.object ?? [:]).merging(t.params) { $1 })
                old["enabled"] = true
                list[i] = .object(old)
            } else { list.append(["type": .string(t.type), "params": .object(t.params)]) }
        }
        first["tools"] = .array(list)
        passes[0] = .object(first)
        top["passes"] = .array(passes)
        if let s = amount("strength") { top["strength"] = n(s) }
        if let c = words["category"]?.text { top["category"] = .string(c) }
        let made = try check(JSON.object(top).string(), name: words["name"]?.text ?? "")
        if let w = made.warnings.first { throw CommandError("The look could not be made: \(w).") }
        return made.json
    }

    /// A tone curve that moves the darker and the lighter half, or nil when neither is moved. The bumps are wide: a curve works on
    /// red, green and blue on their own, so a sudden bend in it would change hues.
    private static func tones(shadows: Double, highlights: Double) -> JSON? {
        guard shadows != 0 || highlights != 0 else { return nil }
        return .array((0...8).map { i in
            let x = Double(i) / 8, u = 1 - x
            // Highest at 0.25 and at 0.75, where they are 0.1055.
            let low = x * u * u * u, high = x * x * x * u
            return .array([n(x), n(x + (shadows * low + highlights * high) / 0.1055 * 0.1)])
        })
    }

    /// What `tones` was asked for when it made this curve; nil for one that was drawn.
    private static func lifted(_ tool: JSON) -> (shadows: Double, highlights: Double)? {
        guard tool["type"]?.text == "curves", tool["enabled"]?.bool != false, let curve = tool["params"]?["curve"]?.object, let p = curve["master"]?.array, p.count == 9, curve.allSatisfy({ $0.key == "master" || $0.value.array?.allSatisfy { $0.array?[0] == $0.array?[1] } ?? true }) else { return nil }
        // At a quarter and at three quarters one bump has nine times the height of the other.
        func rise(_ i: Int) -> Double { ((p[i].array?.last?.double ?? 0) - Double(i) / 8) * 1.055 }
        let a = 0.10546875, b = a / 9, k = (a * a - b * b) / 1e4, s = ((a * rise(2) - b * rise(6)) / k).rounded() / 1e4, h = ((a * rise(6) - b * rise(2)) / k).rounded() / 1e4
        guard let made = tones(shadows: s, highlights: h)?.array else { return nil }
        return zip(made, p).allSatisfy { m, q in zip(m.array ?? [], q.array ?? []).allSatisfy { abs(($0.double ?? 9) - ($1.double ?? -9)) < 1e-4 } } ? (s, h) : nil
    }

    /// The direction of a color on a color wheel, or nil for grays.
    private static func hue(_ c: RGBA) -> Double? {
        let top = max(c.r, c.g, c.b), span = top - min(c.r, c.g, c.b)
        guard span > 0.02 else { return nil }
        let h: Double
        if top == c.r { h = (c.g - c.b) / span } else if top == c.g { h = 2 + (c.b - c.r) / span } else { h = 4 + (c.r - c.g) / span }
        return (h * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The words a tool's setting can have, or with "names" what they are called where a look is described.
    private static func options(_ type: String, _ setting: String, _ list: String = "options") throws -> [String] {
        let tool = try tools().array?.first { $0["type"]?.text == type }
        return (tool?["settings"]?.array?.first { $0["key"]?.text == setting }?[list]?.array ?? []).compactMap(\.text)
    }
}
