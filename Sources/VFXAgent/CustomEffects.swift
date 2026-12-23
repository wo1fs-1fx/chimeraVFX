import Foundation
import VFXCore
import VFXRender

/// Effects that agents and people write themselves: a JSON file each in the Effects folder, known like the built-in ones.
public enum CustomEffects {
    public static var folder: URL { Places.home.appendingPathComponent("Effects", isDirectory: true) }
    nonisolated(unsafe) private static var mine: Set<String> = []
    private static let lock = NSLock()

    /// True for effects made here rather than shipped with the app.
    public static func isMine(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return mine.contains(id) }
    /// Where one of them is kept.
    public static func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).json") }

    private static func add(_ d: EffectDef) {
        lock.lock(); mine.insert(d.id); lock.unlock()
        EffectRegistry.shared.register([d])
    }

    /// Makes the saved ones known. Files that can't be read are left alone; they show up when they are used.
    static func load() {
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where f.hasSuffix(".json") {
            guard let d = try? Data(contentsOf: folder.appendingPathComponent(f)), let j = try? JSON.parse(d), let def = try? read(j), isMine(def.id) || EffectRegistry.shared[def.id] == nil else { continue }
            add(def)
        }
    }

    /// Checks an effect, tries it out, saves it and makes it known. Also returns how long a picture in HD takes, in milliseconds, and where the
    /// one it takes the place of is kept.
    static func save(_ j: JSON) throws -> (def: EffectDef, time: Double, before: URL?) {
        let def = try read(j)
        // (By the name of a built-in one that one is found, whatever the id is.)
        let names = [def.id, def.name].map(Easing.key)
        if !isMine(def.id), let d = EffectRegistry.shared.all.first(where: { !isMine($0.id) && (names.contains(Easing.key($0.id)) || names.contains(Easing.key($0.name))) }) {
            throw CommandError("“\(d.id)” is the built-in effect \(d.name). Give yours another \(j["id"] == nil ? "name" : "“name” and “id”").")
        }
        try check(def)
        let time = try GPU.shared.trial(def), to = file(def.id), new = j.data(pretty: true)
        var before: URL?
        if let old = try? Data(contentsOf: to), old != new {
            let u = Files.aside("\(def.id) before", ".json", in: Places.projects.appendingPathComponent(".trash", isDirectory: true))
            if (try? old.write(to: u)) != nil { before = u }
        }
        try Files.write(new, to: to)
        add(def)
        return (def, time, before)
    }

    /// Moves one to the Trash. Clips that have it keep it until the app is started again. (What tests make doesn't go to the person's Trash.)
    public static func delete(_ id: String) throws {
        guard isMine(id) else { throw CommandError("“\(id)” isn't one of your own effects.") }
        let fm = FileManager.default
        if ProcessInfo.processInfo.environment["CHIMERAVFX_HOME"] == nil { try fm.trashItem(at: file(id), resultingItemURL: nil) } else { try fm.removeItem(at: file(id)) }
        lock.lock(); mine.remove(id); lock.unlock()
        EffectRegistry.shared.retire(id)
    }

    /// Compiles it. What comes out is kept for when it is used.
    private static func check(_ def: EffectDef) throws {
        guard var e = GPU.shared.check(def) else { return }
        e = String(e.dropFirst("\(def.id): ".count))
        let start = "the shader does not compile: "
        guard e.hasPrefix(start) else { throw CommandError("\(e) Nothing was saved.") }
        let lines = e.dropFirst(start.count).components(separatedBy: " | ").map { $0.hasPrefix("\(def.id):") ? "shader" + $0.dropFirst(def.id.count) : $0 }
        let source = def.shader.components(separatedBy: "\n")
        // "shader:3:12: error: …" with the line it is about.
        let shown = lines.map { l -> String in
            let p = l.split(separator: ":", maxSplits: 3).map(String.init)
            guard p.count == 4, let n = Int(p[1]), source.indices.contains(n - 1) else { return l }
            return "line \(n):\(p[3])\n    \(source[n - 1].trimmingCharacters(in: .whitespaces))"
        }
        throw CommandError("The shader does not compile, so nothing was saved:\n\(shown.joined(separator: "\n"))\nInside it there are: fx.uv, fx.size, fx.time, fx.src(uv), and p.<setting> for each setting; it returns premultiplied float4. See the guide, topic “shaders”.")
    }

    // MARK: Reading a definition

    static func read(_ j: JSON) throws -> EffectDef {
        guard let name = j.first("name", "title")?.text ?? j["id"]?.text, !name.isEmpty else { throw CommandError("The effect needs a “name”.") }
        let id = camel(j["id"]?.text ?? name)
        guard !id.isEmpty else { throw CommandError("“\(name)” has no letters or digits to make an id from.") }
        guard var shader = j.first("shader", "code", "source", "metal")?.text else { throw CommandError("The effect needs a “shader”: Metal text with a function float4 effect(FX fx, P p).") }
        let kind = try j["kind"]?.text.map { s -> EffectDef.Kind in
            guard let k = ["effect": .filter][Easing.key(s)] ?? EffectDef.Kind(rawValue: Easing.key(s)), k != .audio else { throw CommandError("“kind” can be filter, generator or transition, not “\(s)”. Sound effects can't be written as shaders.") }
            return k
        } ?? .filter
        let category = try word(j["category"], EffectCategory.self, "category") ?? (kind == .transition ? .transition : (kind == .generator ? .generate : .stylize))
        let params = try (Call.unpacked(j.first("params", "settings", "parameters") ?? .array([])).array ?? []).map(param)
        guard name.count <= 80 else { throw CommandError("The name of an effect can have at most 80 letters.") }
        if let twice = Dictionary(grouping: params, by: \.id).first(where: { $0.value.count > 1 })?.key { throw CommandError("Two settings are called “\(twice)”.") }
        let ids = params.map(\.id)
        /// A number, or a setting that holds it.
        func source(_ v: JSON?, _ what: String) throws -> (@Sendable (ParamValues) -> Double)? {
            guard let v else { return nil }
            if let d = v.double { return { _ in d } }
            guard let s = v.text, ids.contains(s) else { throw CommandError("\(what) is a number or the id of a setting (\(ids.joined(separator: ", "))), not \(Read.quoted(v)).") }
            return { $0[s] }
        }
        var passes: [Pass] = []
        for p in j["passes"]?.array ?? [] {
            let scale = (p["scale"]?.double ?? 1).clamped(0.03, 1), input = p["input"]?.int
            if let r = try source(p.first("blur", "radius"), "“blur”") { passes.append(.blur(scale: scale, linear: p["linear"]?.bool ?? false, input: input, r)); continue }
            guard let f = p.first("run", "function", "name")?.text ?? p.text else { throw CommandError("A pass is {\"run\": \"function\", \"scale\": 1} or {\"blur\": radius, \"scale\": 0.5}.") }
            let times = try source(p["times"], "“times”")
            passes.append(.run(f, scale: scale, input: input) { v in Int((times?(v) ?? 1).clamped(1, 64)) })
        }
        if passes.isEmpty {
            passes = [.run("effect")]
            // Only the inside of the function was sent. It stays on its lines, so errors point at the right ones.
            if !shader.contains("effect("), !shader.contains("float4 "), shader.contains("return") || !shader.contains("{") { shader = "float4 effect(FX fx, P p) { \(shader)\n}" }
        }
        for case .shader(let f) in passes.map(\.work) where !shader.contains(f) { throw CommandError("The shader has no function “\(f)”. It needs: float4 \(f)(FX fx, P p) { … }") }
        let presets = (j["presets"]?.array ?? []).compactMap { p -> EffectPreset? in
            guard let n = p["name"]?.text, let v = (p["values"] ?? p["params"])?.object else { return nil }
            return EffectPreset(n, v.compactMapValues { x in (try? x.decode(Value.self)) })
        }
        let clock = ["fx.time", "fx.frame", "fx.beat", "fx.loud", "fx.progress"].contains { shader.contains($0) }
        return EffectDef(id, name, category, kind: kind, about: j.first("about", "description")?.text ?? "\(name), made with create_effect.", tags: j["tags"]?.strings ?? [], params: params, presets: presets,
                         passes: passes, assets: try (j["assets"]?.strings ?? []).map(asset), memory: try memory(j["memory"], source), animated: j["animated"]?.bool ?? clock,
                         margin: try source(j["margin"], "“margin”"), follows: { [needs = EffectDef.reads(shader)] _ in needs }, foreign: true, shader: shader)
    }

    /// "Heat Wave" → heatWave
    static func camel(_ s: String) -> String {
        let w = s.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
        guard let first = w.first else { return "" }
        let one = first.prefix(1).lowercased() + first.dropFirst()
        let id = ((w.count == 1 || first != first.uppercased()) ? one : first.lowercased()) + w.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return id.first?.isNumber == true ? "fx" + id : id
    }

    private static func word<T: RawRepresentable & CaseIterable>(_ j: JSON?, _: T.Type, _ what: String) throws -> T? where T.RawValue == String {
        guard let s = j?.text, !s.isEmpty else { return nil }
        if let v = T.allCases.first(where: { Easing.key($0.rawValue) == Easing.key(s) }) { return v }
        throw CommandError("“\(what)” can be \(Read.list(T.allCases.map(\.rawValue), "or")), not “\(s)”.")
    }

    private static func asset(_ s: String) throws -> EffectAsset {
        switch Easing.key(s) {
        case "bluenoise", "noise": return .blueNoise
        case "subject", "person": return .subject
        case "sound", "audio": return .sound
        default: throw CommandError("“assets” can be blueNoise, subject or sound, not “\(s)”.")
        }
    }

    private static func memory(_ j: JSON?, _ source: (JSON?, String) throws -> (@Sendable (ParamValues) -> Double)?) throws -> EffectMemory {
        guard let j, let s = j.text ?? j.object?.keys.first else { return .none }
        switch Easing.key(s) {
        case "none", "": return .none
        case "previousframe", "previous", "before": return .previousFrame
        case "feedback", "last": let n = try source(j["feedback"], "“feedback”"); return .feedback { v in Int((n?(v) ?? 30).clamped(1, 120)) }
        case "frames", "echo":
            guard let list = j["frames"]?.array?.compactMap(\.double), !list.isEmpty else { throw CommandError("“memory” with frames is {\"frames\": [-0.1, -0.2]}: seconds relative to now.") }
            return .frames { _, _, _ in Array(list.prefix(8)) }
        default: throw CommandError("“memory” can be none, previousFrame, feedback or {\"frames\": [-0.1, -0.2]}, not “\(s)”.")
        }
    }

    /// {"id": "amount", "kind": "percent", "default": 50, "min": 0, "max": 100}
    static func param(_ j: JSON) throws -> ParamSpec {
        guard let raw = j.first("id", "name")?.text, case let id = camel(raw), !id.isEmpty else { throw CommandError("Every setting needs an “id”, like {\"id\": \"amount\", \"kind\": \"percent\", \"default\": 50}.") }
        guard id != "mix" else { throw CommandError("Every effect has “mix” already; call this setting something else.") }
        let name = j["name"]?.text ?? raw.prefix(1).uppercased() + raw.dropFirst(), help = j.first("help", "about", "description")?.text ?? ""
        let def = j.first("default", "def", "value"), range = j["range"]?.array?.compactMap(\.double) ?? []
        let k = Easing.key(j.first("kind", "type")?.text ?? (def?.object != nil || def?.array != nil ? "spot" : (def.map { if case .bool = $0 { return "toggle" } else if case .string(let s) = $0, RGBA(s) != nil { return "color" } else { return "number" } } ?? "number")))
        func bounds(_ lo: Double, _ hi: Double) throws -> ClosedRange<Double> {
            let a = (j["min"]?.double ?? range.first ?? lo).clamped(-1e9, 1e9), b = (j["max"]?.double ?? range.last ?? hi).clamped(-1e9, 1e9)
            guard a < b else { throw CommandError("“\(id)”: min has to be smaller than max.") }
            return a...b
        }
        func number(_ d: Double, _ r: ClosedRange<Double>) -> Double { (def?.double ?? d).clamped(r.lowerBound, r.upperBound) }
        switch k {
        case "number", "float", "slider", "double": let r = try bounds(0, max(1, def?.double ?? 1)); return .number(id, name, number(r.lowerBound, r), r, .none, help)
        case "integer", "int": let r = try bounds(0, max(10, def?.double ?? 10)); return .integer(id, name, Int(number(r.lowerBound, r)), Int(r.lowerBound)...Int(r.upperBound), help)
        case "percent", "percentage": let r = try bounds(0, 100); return .percent(id, name, number(50, r), r, help)
        case "px", "pixels", "size", "length": let r = try bounds(0, 500); return .px(id, name, number(20, r), r, help)
        case "angle", "degrees", "rotation": let r = try bounds(-36000, 36000); return .angle(id, name, number(0, r), help, r)
        case "spot", "point", "position", "center":
            let p = (def.flatMap(Read.numbers) ?? []).map { $0.value.clamped(-1000, 1000) }
            return .spot(id, name, p.first ?? 50, p.last ?? 50, help)
        case "color", "colour": let c = def.flatMap(Read.color) ?? .white; return .color(id, name, c.hex, help)
        case "toggle", "bool", "boolean", "switch", "flag": return .toggle(id, name, def?.bool ?? false, help)
        case "choice", "enum", "select", "options":
            let o = (j.first("options", "values", "choices") ?? .null).strings ?? []
            guard o.count > 1 else { throw CommandError("“\(id)” needs “options”: at least two words.") }
            return .choice(id, name, def?.text.flatMap { o.contains($0) ? $0 : nil } ?? o[0], o.map { ($0, $0.prefix(1).uppercased() + $0.dropFirst()) }, help)
        case "curve": return .curve(id, name, help)
        case "seed": return .integer(id, name, Int(number(1, 0...9999)), 0...9999, help)
        default: throw CommandError("“\(id)”: the kind can be number, integer, percent, px, angle, spot, color, toggle, choice or curve, not “\(k)”.")
        }
    }
}
