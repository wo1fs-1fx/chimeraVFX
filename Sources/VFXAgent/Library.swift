import Foundation
import VFXCore
import VFXRender

/// What there is to choose from, written so that a small model finds the right thing without reading all of it.
enum Library {
    static let kinds = ["effects", "generators", "transitions", "sounds", "motions", "titles", "looks", "stacks", "easings"]
    private static let limit = 40

    /// One list for everything in the library.
    static func list(_ call: Call) throws -> CommandResult {
        let kind = try call.choice("kind", kinds, also: ["effect": "effects", "filters": "effects", "filter": "effects", "generator": "generators", "generated": "generators", "transition": "transitions", "audio": "sounds", "sound": "sounds", "audioeffects": "sounds",
                                                          "motion": "motions", "animations": "motions", "title": "titles", "texts": "titles", "look": "looks", "grades": "looks", "stack": "stacks", "easing": "easings", "ease": "easings", "all": "effects"]) ?? "effects"
        switch kind {
        case "motions": return try motions(call)
        case "titles": return try titles(call)
        case "looks": return try looks(call)
        case "stacks": return try stacks(call)
        case "easings": return easings()
        default: return try effects(call, [["effects": .filter, "generators": .generator, "transitions": .transition, "sounds": .audio][kind] ?? .filter])
        }
    }

    /// Without a question: names by category. With one: the best answers with what they do.
    static func effects(_ call: Call, _ of: Set<EffectDef.Kind>) throws -> CommandResult {
        let all = EffectRegistry.shared.all.filter { of.contains($0.kind) }, what = of.contains(.filter) ? "effect" : (of.contains(.generator) ? "generator" : (of.contains(.transition) ? "transition" : "sound effect"))
        if all.isEmpty { return CommandResult("There are no \(what)s in this version.", data: ["results": []]) }
        var query = try call.text("query") ?? ""
        var category: EffectCategory?
        if call.op.arg("category") != nil, let c = try call.text("category") {
            guard let x = Library.category(c) else { throw CommandError("There is no category “\(c)”. Categories: \(EffectCategory.allCases.filter { c in all.contains { $0.category == c } }.map { "\($0.rawValue) (\($0.name))" }.joined(separator: ", ")).") }
            category = x
        } else if let x = Library.category(query) { category = x; query = "" }
        if query.isEmpty, category == nil, all.count > 12 {
            let groups = EffectCategory.allCases.compactMap { c -> String? in
                let l = all.filter { $0.category == c }
                return l.isEmpty ? nil : "\(c.name): \(l.map(\.id).joined(separator: ", "))"
            }
            return CommandResult("\(all.count) \(what)s. Ask with “query” (\"old tape\", \"neon\") or a category to read what they do; describe_effect tells everything about one.\n" + groups.joined(separator: "\n"), data: .null)
        }
        var hits = EffectRegistry.shared.search(query, kinds: of, category: category)
        if hits.isEmpty, let d = EffectRegistry.shared.find(query, kinds: of) ?? Slug.nearest(query, in: all.map(\.name)).flatMap({ n in all.first { $0.name == n } }) { hits = [d]; call.warn("Nothing fits “\(query)” exactly; this is the closest.") }
        if hits.isEmpty { return CommandResult("No \(what) fits “\(query)”. Try another word, or leave “query” out to see all names.", data: ["results": []]) }
        // Sound and transitions are asked for by name in the wrong list now and then.
        return CommandResult("\(Read.count(hits.count, what))\(hits.count > limit ? ", the best \(limit)" : ""):\n" + hits.prefix(limit).map { "\($0.id): \($0.name) — \($0.about)" }.joined(separator: "\n"), data: ["results": .list(hits.prefix(limit).map(\.id))])
    }

    private static func category(_ s: String) -> EffectCategory? {
        let k = Easing.key(s)
        return EffectCategory.allCases.first { Easing.key($0.rawValue) == k || Easing.key($0.name) == k } ?? ["tape": .retro, "film": .retro, "vhs": nil, "sharpen": .blur, "cutout": .key, "sketch": .paint, "dither": .print, "grunge": .print, "layout": .frame][k] ?? nil
    }

    /// Everything about one effect, generator or transition.
    static func describe(_ d: EffectDef) -> String {
        var out = ["\(d.name) (\(d.id)), \(d.kind == .filter ? "an effect" : (d.kind == .audio ? "a sound effect" : "a \(d.kind.rawValue)")) in \(d.category.name)\(CustomEffects.isMine(d.id) ? ", made here" : ""): \(d.about)"]
        for s in d.allParams { out.append("  \(setting(s))") }
        if d.allParams.isEmpty { out.append("  no settings") }
        if !d.presets.isEmpty { out.append("presets: \(d.presets.map(\.name).joined(separator: ", "))") }
        out.append("example: \(example(d))")
        return out.joined(separator: "\n")
    }

    /// "amount: Amount, 50% (0 to 100%). How much of it shows"
    static func setting(_ s: ParamSpec) -> String {
        let def = s.describe(s.def)
        var t = "\(s.id): "
        switch s.kind {
        case .choice: t += "\(s.options.map(\.id).joined(separator: " | ")) (\(s.def.text) without it)"
        case .toggle: t += "true or false (\(s.def.bool ? "true" : "false") without it)"
        case .color: t += "a color (\(s.def.color.hex))"
        case .curve, .outline, .look, .lut, .media, .text, .font: t += ["curve": "a curve", "outline": "an outline", "look": "a ChimeraFX look", "lut": "path of a .cube file", "media": "a media item", "text": "text\(s.def.text.isEmpty ? "" : " (“\(s.def.text)”)")", "font": "a font family"][s.kind.rawValue] ?? ""
        default: t += "\(def)\(Read.bounds(s).flatMap { b in abs(s.range?.upperBound ?? 0) >= 30_000 ? nil : " (\(b))" } ?? "")"
        }
        if let c = s.condition { t += ", with \(c.param) \(Read.list(c.values, "or"))" }
        if !s.help.isEmpty { t += ". \(s.help)" }
        return t
    }

    static func example(_ d: EffectDef) -> String {
        let s = d.params.first { [.number, .angle].contains($0.kind) }
        let some = s.map { p -> String in let r = p.range ?? 0...100, v = (p.def.number + min(r.upperBound, p.def.number * 2 + 10)) / 2; return "{\"\(p.id)\": \(p.integer || abs(v) > 10 ? v.rounded().short : v.short)}" } ?? "{}"
        switch d.kind {
        case .generator: return "{\"op\": \"add_generator\", \"project\": \"trip\", \"generator\": \"\(d.id)\", \"settings\": \(some), \"duration\": 5}"
        case .transition: return "{\"op\": \"add_transition\", \"project\": \"trip\", \"transition\": \"\(d.id)\", \"clip\": \"c2\", \"duration\": 0.5}"
        default: return "{\"op\": \"add_effect\", \"project\": \"trip\", \"clip\": \"c1\", \"effect\": \"\(d.id)\", \"settings\": \(some)}"
        }
    }

    // MARK: Ready-made things

    /// Items whose words fit a query, or all of them. A group's name shows the group.
    private static func pick<T>(_ call: Call, _ all: [T], _ what: String, group: (T) -> [String], words: (T) -> String, line: (T) -> String) throws -> CommandResult {
        if all.isEmpty { return CommandResult("There are no \(what)s in this version.", data: ["results": []]) }
        let q = try call.text("query") ?? "", k = Easing.key(q)
        var hits = k.isEmpty ? all : all.filter { group($0).contains { Easing.key($0) == k || Easing.key($0) + "s" == k } }
        if hits.isEmpty {
            let w = q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            hits = all.filter { x in let t = words(x).lowercased(); return w.allSatisfy { t.contains($0) } }
            if hits.isEmpty { hits = all.filter { x in let t = words(x).lowercased(); return w.contains { t.contains($0) } } }
        }
        if hits.isEmpty { return CommandResult("No \(what) fits “\(q)”. These are all: \(all.map { words($0).components(separatedBy: "\n")[0] }.joined(separator: ", ")).", data: ["results": []]) }
        return CommandResult("\(Read.count(hits.count, what)):\n" + hits.map(line).joined(separator: "\n"), data: ["results": .list(hits.map { words($0).components(separatedBy: "\n")[0] })])
    }

    static func motions(_ call: Call) throws -> CommandResult {
        try pick(call, PresetRegistry.shared.motions, "motion", group: { [$0.group.rawValue, $0.group.name] }, words: { "\($0.name)\n\($0.id) \($0.about) \($0.tags.joined(separator: " "))" },
                 line: { "\($0.name) (\($0.group.name)\($0.group == .camera || $0.group == .loop ? ", whole clip" : ", \($0.duration.short) s")): \($0.about)" })
    }

    static func titles(_ call: Call) throws -> CommandResult {
        try pick(call, PresetRegistry.shared.titles, "title", group: { [$0.group.rawValue, $0.group.name] }, words: { "\($0.name)\n\($0.id) \($0.about) \($0.tags.joined(separator: " "))" },
                 line: { "\($0.name) (\($0.group.name), \($0.duration.short) s; texts: \($0.fields.map { "\($0.name)" }.joined(separator: ", "))): \($0.about)" })
    }

    static func stacks(_ call: Call) throws -> CommandResult {
        try pick(call, PresetRegistry.shared.stacks, "stack", group: { _ in [] }, words: { "\($0.name)\n\($0.id) \($0.about) \($0.tags.joined(separator: " "))" },
                 line: { "\($0.name) (\($0.effects.map { EffectRegistry.shared[$0.type]?.name ?? $0.type }.joined(separator: " + "))): \($0.about)" })
    }

    static func looks(_ call: Call) throws -> CommandResult {
        try pick(call, LookStore.shared.all, "look", group: { [$0.category] + ($0.origin == .mine ? ["mine", "saved"] : []) }, words: { "\($0.name)\n\($0.id) \($0.category)" },
                 line: { "\($0.name) (\($0.category)\($0.origin == .mine ? ", saved by the user" : ""))" })
    }

    static func easings() -> CommandResult {
        CommandResult("Easings:\n" + Easing.all.map { "\($0.id): \($0.about)" }.joined(separator: "\n") + "\nOr a cubic bezier: \"0.2, 0.9, 0.1, 1\".", data: ["results": .list(Easing.all.map(\.id))])
    }
}
