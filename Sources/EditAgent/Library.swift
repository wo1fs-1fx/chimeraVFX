import EditCore
import EditRender
import Foundation

/// What there is to choose from, written so that a small model finds the right thing without reading all of it.
enum Library {
    static let kinds = ["effects", "generators", "transitions", "sounds", "motions", "titles", "looks", "stacks", "easings"]
    private static let limit = 40

    /// One list for everything in the library.
    static func list(_ call: Call) throws -> CommandResult {
        // "stacks" as the question means the list of them.
        let query = try call.text("query") ?? "", asked = Easing.key(query)
        let named = try call.choice("kind", kinds, also: ["effect": "effects", "filters": "effects", "filter": "effects", "generator": "generators", "generated": "generators", "transition": "transitions", "audio": "sounds", "sound": "sounds", "audioeffects": "sounds",
                                                          "motion": "motions", "animations": "motions", "title": "titles", "texts": "titles", "look": "looks", "grades": "looks", "stack": "stacks", "easing": "easings", "ease": "easings", "all": "all"])
        func kind(_ word: String) -> String? { word.isEmpty ? nil : kinds.first { $0 == word || $0 == word + "s" } }
        var chosen = named == "all" ? nil : named
        if chosen == nil, let k = kind(asked) { chosen = k; call.forget("query") }
        // Lists that people take for categories.
        if chosen == nil, call.op.arg("category") != nil, let k = kind(Easing.key(try call.text("category") ?? "")) { chosen = k; call.forget("category") }
        switch chosen {
        case "motions": return try motions(call)
        case "titles": return try titles(call)
        case "looks": return try looks(call)
        case "stacks": return try stacks(call)
        case "easings": return easings()
        case let kind?: return try effects(call, [["effects": .filter, "generators": .generator, "transitions": .transition, "sounds": .audio][kind] ?? .filter])
        case nil: break
        }
        if call.has("category") || category(query) != nil { return try effects(call, nil) }
        if !asked.isEmpty { return everything(query, call) }
        let names = try effects(call, [.filter]), others = kinds.dropFirst().map { "\"\($0)\"" }.joined(separator: ", ")
        // (Before the last line, which says how one is used.)
        let last = names.message.range(of: "\n\(Echo.use)", options: .backwards)?.lowerBound ?? names.message.endIndex
        return CommandResult("\(names.message[..<last])\nThere is more, with \"kind\": \(others).\(names.message[last...])", data: names.data)
    }

    /// What someone looks for can be an effect, a transition, a movement or a title, and they don't know on which list it is. So all of it
    /// is searched, and every group of answers says which command uses it.
    private static func everything(_ query: String, _ call: Call) -> CommandResult {
        typealias Hit = (id: String, name: String, about: String, score: Int)
        // (“A bit warmer” isn't about bits.)
        let query = Words.portion(query) { how, _ in Op.words(how).contains("a") }?.of ?? query
        let asked = SearchWords(query)
        var groups: [(title: String, command: String, kind: String, hits: [Hit])] = []
        for (kind, title, command, list) in [(EffectDef.Kind.filter, "Effects", "add_effect", "effects"), (.transition, "Transitions", "add_transition", "transitions"),
                                             (.generator, "Generators", "add_generator", "generators"), (.audio, "Sound effects", "add_effect", "sounds")] {
            var hits: [Hit] = EffectRegistry.shared.ranked(query, kinds: [kind]).map { ($0.def.id, $0.def.name, $0.def.about, $0.score) }
            // What the word usually means comes first.
            if let d = Words.known(query, [kind]) ?? between(query, [kind]) ?? Words.ready(query, [kind])?.def ?? Words.within(query, [kind]) { hits = [(d.id, d.name, d.about, max(14, hits.first?.score ?? 0))] + hits.filter { $0.id != d.id } }
            groups.append((title, command, list, first(hits, called: query) { [$0.id, $0.name] }))
        }
        func rank<T>(_ all: [T], _ words: (T) -> (name: String, about: String, text: SearchText)) -> [Hit] {
            first(SearchText.ranked(all.map { let w = words($0); return (w, w.text) }, asked).map { ("", $0.item.name, $0.item.about, $0.fit.score) }, called: query) { [$0.name] }
        }
        let ready = PresetRegistry.shared
        groups.append(("Movements", "apply_motion", "motions", rank(ready.motions) { ($0.name, $0.about, SearchText($0)) }))
        groups.append(("Titles", "add_title", "titles", rank(ready.titles) { ($0.name, $0.about, SearchText($0)) }))
        groups.append(("Stacks, several effects at once", "apply_stack", "stacks", rank(ready.stacks) { ($0.name, $0.about, SearchText($0)) }))
        var graded = rank(LookStore.shared.all) { ($0.name, $0.about.isEmpty ? ChimeraFX.describe($0) : $0.about, SearchText($0.name, id: $0.id, groups: [$0.category])) }
        // What a word means for a look stands in no description: "cinematic", "warm cinematic color grade". Two of three searches for one showed none.
        let colors: Set<String> = ["color", "colors", "colour", "colours", "grade", "grading", "look", "looks", "lut", "tone", "tones"], isColor = Op.words(query).contains(where: colors.contains)
        var grade = ""
        if let l = Words.look(query) ?? (isColor ? Library.looks(fitting: Op.words(query).filter { !colors.contains($0) }.joined(separator: " ")).first ?? Op.words(query).lazy.compactMap { Words.look($0) }.first : nil) {
            graded = [("", l.name, l.about.isEmpty ? ChimeraFX.describe(l) : l.about, max(14, graded.first?.score ?? 0))] + graded.filter { $0.name != l.name }
            if isColor { grade = l.name }
        }
        groups.append(("Looks, color grades", "apply_look", "looks", graded))

        // The best group comes first and gets the most room; what only mentions the word somewhere is left out when others are named after it.
        let best = groups.flatMap(\.hits).map(\.score).max() ?? 0
        groups = groups.map { g in (g.title, g.command, g.kind, g.hits.filter { $0.score * 3 >= best || !grade.isEmpty && $0.name == grade }) }.filter { !$0.hits.isEmpty }
        // Who asks for a look sees that first, but for something that is really called that: “Color Pop”, “old film look”, “old tv look”. (“Warm” is only a setting.)
        let names = [query, Words.styled(query) == nil ? nil : Words.known(query, [.filter]).flatMap { Words.about(query, $0) == nil ? $0.id : nil }].compactMap { $0.map(Easing.key) }
        func order(_ hits: [Hit]) -> Int { grade.isEmpty ? hits[0].score : names.contains(Easing.key(hits[0].id)) || names.contains(Easing.key(hits[0].name)) ? 2000 : hits[0].name == grade ? 1000 : hits[0].score }
        groups = groups.enumerated().sorted { a, b in let x = order(a.element.hits), y = order(b.element.hits); return x == y ? a.offset < b.offset : x > y }.map(\.element)
        let byHand = hand(asked.list), follows = Track.isMeant(query)
        if groups.isEmpty, byHand == nil, !follows {
            let all = EffectRegistry.shared.all
            guard let d = Words.find(query) ?? Words.near(query, all.map(\.name)).flatMap({ n in all.first { $0.name == n } }) else {
                return CommandResult("No effect fits “\(query)”, and no transition, movement or title. Try another word, or leave “query” out to see all names.", data: ["results": []])
            }
            groups = [(d.kind == .transition ? "Transitions" : (d.kind == .generator ? "Generators" : "Effects"), d.kind == .transition ? "add_transition" : (d.kind == .generator ? "add_generator" : "add_effect"), "effects", [(d.id, d.name, d.about, 1)])]
            call.warn("Nothing fits “\(query)” exactly; this is the closest.")
        }
        var out: [String] = [], ids: [String] = []
        for (i, g) in groups.enumerated() {
            let room = i == 0 ? 8 : 4, shown = g.hits.prefix(room), long = g.hits.count <= 3
            // (With the argument: "effect": "Golden Reel" was sent for a look.)
            let arg = Op.find(g.command)?.args.first { $0.required && $0.name != "clip" }?.name ?? (g.command == "apply_look" ? "look" : g.command == "add_transition" ? "transition" : "title")
            out.append("\(g.title) (\(g.command) with \"\(arg)\"):")
            for h in shown { out.append("  \(h.id.isEmpty ? h.name : "\(h.id): \(h.name)") — \(long ? h.about : first(h.about))"); ids.append(h.id.isEmpty ? h.name : h.id) }
            if g.hits.count > room { out.append("  … and \(g.hits.count - room) more with \"kind\": \"\(g.kind)\"") }
        }
        if let byHand { out.append("By hand, for any property: \(byHand)") }
        if let f = fade(query) { out.insert(f.text, at: 0) }
        if follows {
            // (In words: an example would name clips that aren't there.)
            let how = Track.subject(query).map { "\"follow\": \"\($0)\"" } ?? "a “box” around it at the time “at”"
            out.insert("To make a title, a sticker or an effect follow what moves in a video: track, with the video in “clip”, \(how), and what goes along in “attach”.", at: 0)
        }
        return CommandResult(out.joined(separator: "\n"), data: ["results": .list(ids)])
    }

    /// What is called exactly that comes first: “Slide to Left” isn't “Slide from Left”.
    private static func first<T>(_ hits: [T], called query: String, _ names: (T) -> [String]) -> [T] {
        let k = Easing.key(query)
        guard let i = hits.firstIndex(where: { names($0).contains { Easing.key($0) == k } }) else { return hits }
        return [hits[i]] + hits[..<i] + hits[(i + 1)...]
    }

    /// A video that fades out is no effect, though it is looked for among them again and again: it is a transition at its end. One that fades in has it at its start, and a sound does it with its volume.
    private static func fade(_ query: String, sound: Bool = false) -> (text: String, use: (command: String, args: [String: JSON]))? {
        let w = Set(Op.words(query)), color = w.contains("white") ? "white" : "black"
        guard isFade(w), w.isDisjoint(with: joins) else { return nil }
        let isIn = !w.isDisjoint(with: ["in", "from", "fadein"]) && w.isDisjoint(with: ["out", "fadeout"]) && !query.lowercased().contains("to \(color)")
        if sound || !w.isDisjoint(with: ["music", "audio", "sound", "sounds", "song", "voice", "volume"]) {
            let args: [String: JSON] = ["clip": "music", "set": [isIn ? "fadeIn" : "fadeOut": 2]]
            return ("To let the sound fade \(isIn ? "in at its start" : "out at its end"): \(Show.call("set", .object(args))).", ("set", args))
        }
        if let id = joining(w) {
            let use = use(.transition, id == "crossfade" ? id : dip(w)), hue = hue(w) ?? (w.contains("black") ? "black" : "a color")
            return ("To let one clip fade \(id == "crossfade" ? "" : "through \(hue) ")into the next: \(Show.call(use.command, .object(use.args))).", use)
        }
        let args: [String: JSON] = ["transition": .string("fade \(isIn ? "from" : "to") \(color)"), "at": isIn ? "start" : "end"]
        return ("To fade the whole video \(isIn ? "in from" : "to") \(color) at its \(isIn ? "start" : "end"): \(Show.call("add_transition", .object(args))). To let one clip fade \(isIn ? "in" : "out"): \(Show.call("apply_motion", ["clip": "<the clip>", "motion": isIn ? "fade in" : "fade out"])).", ("add_transition", args))
    }
    private static func isFade(_ w: Set<String>) -> Bool { !w.isDisjoint(with: fades) }
    private static let fades: Set<String> = ["fade", "fades", "fadeout", "fadein", "fading"]
    /// “Fade through black”, a “smooth fade” and a “fade transition” are for a cut: the transition that is meant.
    private static func joining(_ w: Set<String>) -> String? {
        let soft: Set<String> = ["smooth", "soft", "gentle", "subtle", "simple", "nice", "clean", "elegant", "transition", "transitions"]
        guard isFade(w), w.contains("through") || !w.isDisjoint(with: soft) && w.subtracting(soft).subtracting(fades).isSubset(of: ["a", "the", "very", "effect"]) else { return nil }
        return w.contains("through") ? "dipToColor" : "crossfade"
    }
    /// (By its id alone it goes through black.)
    private static func dip(_ w: Set<String>) -> String { hue(w).map { "fade through \($0)" } ?? "dipToColor" }
    private static func hue(_ w: Set<String>) -> String? { w.intersection(Words.colors).subtracting(["black"]).min() }
    private static let joins: Set<String> = ["cross", "between", "dissolve"]
    /// “Fade between clips” is a cross dissolve, unless it goes through a color.
    private static func between(_ query: String, _ of: Set<EffectDef.Kind>?) -> EffectDef? {
        let w = Set(Op.words(query))
        guard of?.contains(.transition) ?? true else { return nil }
        return isFade(w) && !w.isDisjoint(with: joins) && w.isDisjoint(with: ["black", "white", "color", "through"]) ? EffectRegistry.shared["crossfade"] : joining(w).flatMap { EffectRegistry.shared[$0] }
    }

    /// The command for a movement that needs nothing ready-made.
    private static func hand(_ words: [String]) -> String? {
        let ways: [(words: Set<String>, property: String, from: String, to: String)] = [
            (["zoom", "scale", "grow", "shrink", "bigger", "smaller", "enlarge", "size"], "scale", "100", "120"),
            (["move", "position", "fly", "pan"], "position", "\"-400, 0\"", "\"0, 0\""),
            (["rotate", "rotation", "spin", "turn", "tilt"], "rotation", "0", "360"),
            (["fade", "opacity", "appear", "disappear", "transparent", "invisible"], "opacity", "0", "100"),
        ]
        guard let w = ways.first(where: { w in words.contains { w.words.contains($0) || ($0.hasSuffix("s") && w.words.contains(String($0.dropLast()))) } }) else { return nil }
        return "{\"op\": \"animate\", \"project\": \"trip\", \"clip\": \"c1\", \"property\": \"\(w.property)\", \"from\": \(w.from), \"to\": \(w.to)}"
    }

    /// Without a question: names by category. With one: the best answers with what they do. No kinds means all of them.
    static func effects(_ call: Call, _ of: Set<EffectDef.Kind>?) throws -> CommandResult {
        let all = EffectRegistry.shared.all.filter { of?.contains($0.kind) ?? true }
        func word(_ k: EffectDef.Kind) -> String { k == .generator ? "generator" : (k == .transition ? "transition" : (k == .audio ? "sound effect" : "effect")) }
        let what = of?.count == 1 ? word(of?.first ?? .filter) : "effect"
        if all.isEmpty { return CommandResult("There are no \(what)s in this version.", data: ["results": []]) }
        var query = try call.text("query") ?? ""
        var category: EffectCategory?, named: EffectDef?
        if call.op.arg("category") != nil, let c = try call.text("category") {
            guard let x = Library.category(c) else { throw CommandError("There is no category “\(c)”. Categories: \(EffectCategory.allCases.filter { c in all.contains { $0.category == c } }.map { "\($0.rawValue) (\($0.name))" }.joined(separator: ", ")).") }
            category = x
        } else if let x = Library.category(query), all.contains(where: { $0.category == x }) {
            // The word may be the name of one of them, too, like grunge: that one comes first.
            named = all.first { [$0.id, $0.name].map(Easing.key).contains(Easing.key(query)) } ?? Words.effect(query, of)
            category = x; query = ""
        }
        if query.isEmpty, category == nil, all.count > 12 {
            let groups = EffectCategory.allCases.compactMap { c -> String? in
                let l = all.filter { $0.category == c }
                return l.isEmpty ? nil : "\(c.name): \(l.map(\.id).joined(separator: ", "))"
            }
            let text = "\(all.count) \(what)s. Ask with “query” (\"old tape\", \"neon\") or a category to read what they do.\n" + groups.joined(separator: "\n")
            return of?.count == 1 ? using(use(of?.first ?? .filter, "<one of these ids>"), text, []) : CommandResult(text, data: .null)
        }
        let ranked = EffectRegistry.shared.ranked(query, kinds: of, category: category)
        var hits = ranked.map(\.def), fits = Dictionary(ranked.map { ($0.def.id, $0.score) }, uniquingKeysWith: max)
        // What the word usually means comes first.
        if let d = named ?? (category == nil ? Words.known(query, of) : nil) ?? between(query, of) { hits = [d] + hits.filter { $0.id != d.id }; fits[d.id] = max(14, fits[d.id] ?? 0) }
        hits = first(hits, called: query) { [$0.id, $0.name] }
        let fade = fade(query, sound: of == [.audio])
        // A category that is too narrow doesn't hide what there is.
        var elsewhere: [EffectDef] = []
        if let category, !query.isEmpty {
            elsewhere = EffectRegistry.shared.search(query, kinds: of).filter { $0.category != category }
            if let d = Words.effect(query, of), d.category != category { elsewhere = [d] + elsewhere.filter { $0.id != d.id } }
        }
        if hits.isEmpty, elsewhere.isEmpty, let d = Words.find(query, kinds: of) ?? Words.near(query, all.map(\.name)).flatMap({ n in all.first { $0.name == n } }) { hits = [d]; call.warn("Nothing fits “\(query)” exactly; this is the closest.") }
        if hits.isEmpty, elsewhere.isEmpty, let fade { return using(fade.use, fade.text, []) }
        if hits.isEmpty, elsewhere.isEmpty { return CommandResult("No \(what) fits “\(query)”. Try another word, or leave “query” out to see all names.", data: ["results": []]) }
        let asked = SearchWords(query)
        func line(_ d: EffectDef, _ long: Bool) -> String { "\(d.id): \(d.name) — \(long ? d.about : first(d.about))" + (d.preset(for: asked).map { " Its preset “\($0.name)” fits." } ?? "") }
        let kinds = Set(hits.map(\.kind)), name = kinds.count == 1 ? word(kinds.first ?? .filter) : what
        var out = [hits.isEmpty ? "Nothing in \(category?.name ?? "this category") fits “\(query)”." : "\(Read.count(hits.count, name))\(hits.count > limit ? ", the best \(limit)" : ""):"] + hits.prefix(limit).map { line($0, hits.count <= 8) }
        if let fade { out.insert(fade.text, at: 0) }
        if !elsewhere.isEmpty { out += ["In other categories:"] + elsewhere.prefix(5).map { line($0, false) } }
        let told = hits.prefix(limit) + elsewhere.prefix(5)
        // (“fits”: from 8 on one of the words is a name or a tag of it.)
        let more: [String: JSON] = ["names": .list(told.map(\.name)), "presets": .list(told.map { $0.preset(for: asked)?.name ?? "" }), "overlays": .list(told.filter(\.isOverlay).map(\.id)), "fits": .array(told.map { .number(Double(fits[$0.id] ?? 0)) })]
        // (A fade is meant by nearly everybody who looks for one.)
        if let fade { return using(fade.use, out.joined(separator: "\n"), told.map(\.id), more) }
        guard kinds.count == 1, let first = hits.first else { return CommandResult(out.joined(separator: "\n"), data: .object(more.merging(["results": .list(told.map(\.id))]) { a, _ in a })) }
        // (A category has them in no order: which one is wanted isn't known.)
        return using(use(first.kind, query.isEmpty && named == nil ? "<one of these ids>" : first.id == "dipToColor" ? dip(Set(Op.words(query))) : first.id), out.joined(separator: "\n"), told.map(\.id), more)
    }

    private static func use(_ kind: EffectDef.Kind, _ id: String) -> (command: String, args: [String: JSON]) {
        switch kind {
        case .generator: return ("add_generator", ["generator": .string(id), "duration": 5])
        case .transition: return ("add_transition", ["clip": "<the clip after the cut>", "transition": .string(id)])
        default: return ("add_effect", ["clip": one, "effect": .string(id)])
        }
    }

    /// The start of a description, which says what it does: enough to pick one from a long list.
    private static func first(_ s: String) -> String {
        let one = s.range(of: ". ").map { String(s[..<$0.lowerBound]) + "." } ?? s
        guard one.count > 90 else { return one }
        let cut = one.prefix(90), end = cut.lastIndex(where: { ",:;".contains($0) }) ?? cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<(cut.distance(from: cut.startIndex, to: end) > 40 ? end : cut.lastIndex(of: " ") ?? cut.endIndex)]) + "…"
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
        if d.kind == .transition { out.append("usually \(Show.seconds(d.length)) on the curve \(d.curve)") }
        if !d.presets.isEmpty { out.append("presets: \(d.presets.map(\.name).joined(separator: ", "))") }
        let needs = d.needs(d.values()), sound = needs.contains(.sound), beats = needs.contains(.beats)
        if sound || beats { out.append("needs: \(beats ? "beats on the timeline (analyze_media with “find”: “beats” and “markers”: true)" : "")\(beats && sound ? " or " : "")\(sound ? "something that can be heard" : "")") }
        if needs.contains(.subject) { out.append("needs: a person or a thing that stands out in the picture") }
        if needs.contains(.face) { out.append("needs: a face in the picture") }
        if Effects.idle.contains(d.id) { out.append("It changes nothing until something is set.") }
        out.append("example: \(d.id == ChimeraFX.effect ? Show.call("apply_look", ["clip": "<the clip>", "look": .string(LookStore.shared.all.first?.name ?? "Golden Reel"), "strength": 70]) : example(d))")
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
        if let c = s.condition { t += ", with \(c.words)" }
        if !s.help.isEmpty { t += ". \(s.help)" }
        return t
    }

    static func example(_ d: EffectDef) -> String {
        let s = d.params.first { [.number, .angle].contains($0.kind) }
        // A bit more than usual, within what the slider covers.
        let some = s.map { p -> String in
            let top = (p.slider ?? p.range)?.upperBound ?? 100, room = top - p.def.number
            let v = room > 0 ? p.def.number + room * 0.3 : p.def.number * 0.7
            return "{\"\(p.id)\": \(p.integer || abs(v) > 10 ? v.rounded().short : ((v * 10).rounded() / 10).short)}"
        } ?? "{}"
        switch d.kind {
        case .generator: return "{\"op\": \"add_generator\", \"project\": \"trip\", \"generator\": \"\(d.id)\", \"settings\": \(some), \"duration\": 5}"
        case .transition: return "{\"op\": \"add_transition\", \"project\": \"trip\", \"transition\": \"\(d.id)\", \"clip\": \"c2\"}"
        default: return "{\"op\": \"add_effect\", \"project\": \"trip\", \"clip\": \"c1\", \"effect\": \"\(d.id)\", \"settings\": \(some)}"
        }
    }

    // MARK: Ready-made things

    /// Items whose words fit a query. A group's name shows the group. Without a query there are only names, by group, when there are many.
    /// `usual`: the name of what is meant by words like "noir" or "lyrics", which stand nowhere in its description. It goes first.
    /// `any`: those that suit whatever was asked for, when nothing is made for it. `use`: the call for the one of this name.
    private static func pick<T>(_ call: Call, _ all: [T], _ what: String, group: (T) -> [String], name: (T) -> String, words: (T) -> SearchText, usual: (String) -> String? = { _ in nil }, any: [String] = [],
                                use: (String) -> (command: String, args: [String: JSON]), line: (T) -> String) throws -> CommandResult {
        if all.isEmpty { return CommandResult("There are no \(what)s in this version.", data: ["results": []]) }
        let q = try call.text("query") ?? "", k = Easing.key(q)
        if k.isEmpty, all.count > 12, group(all[0]).last != nil {
            var order: [String] = [], names: [String: [String]] = [:]
            for x in all { let g = group(x).last ?? "Other"; if names[g] == nil { order.append(g) }; names[g, default: []].append(name(x)) }
            return using(use(any.first ?? "<one of these names>"), "\(all.count) \(what)s. Ask with “query” (a group or a word) to read what they do.\n" + order.map { "\($0): \((names[$0] ?? []).joined(separator: ", "))" }.joined(separator: "\n"), all.map(name))
        }
        var hits = k.isEmpty ? all : all.filter { group($0).contains { Easing.key($0) == k || Easing.key($0) + "s" == k } }
        if hits.isEmpty {
            let found = SearchText.ranked(all.map { ($0, words($0)) }, SearchWords(q)), best = found.first?.fit.score ?? 0
            // What only mentions one of the words somewhere is left out.
            hits = found.filter { $0.fit.score * 3 >= best }.map(\.item)
            if let n = usual(q), let x = all.first(where: { name($0) == n }) { hits = [x] + hits.filter { name($0) != n } }
            hits = first(hits, called: q) { [name($0)] }
        }
        if hits.isEmpty {
            let good = all.filter { any.contains(name($0)) }
            guard let first = good.first else { return CommandResult("No \(what) fits “\(q)”. These are all: \(all.map(name).joined(separator: ", ")).", data: ["results": []]) }
            return using(use(name(first)), "No \(what) is made for “\(q)”. These suit nearly everything:\n" + good.map(line).joined(separator: "\n"), [])
        }
        return using(use(k.isEmpty ? any.first ?? "<one of these names>" : name(hits[0])), "\(Read.count(hits.count, what)):\n" + hits.map(line).joined(separator: "\n"), hits.map(name))
    }

    /// An answer with the call that uses what was found as its last line. Without it small models went on searching: after the list of titles one was
    /// put in 7 times of 8 with this line, and once without it. (Not where effects, titles and transitions are found together: what the line names is
    /// taken as it stands, and which of them it has to be only the one who asked can tell.)
    private static func using(_ use: (command: String, args: [String: JSON]), _ text: String, _ results: [String], _ more: [String: JSON] = [:]) -> CommandResult {
        CommandResult("\(text)\n\(Echo.use)\(Show.call(use.command, .object(use.args)))", data: .object(more.merging(["results": .list(results)]) { a, _ in a }))
    }
    private static let one: JSON = "<the clip>"

    static func motions(_ call: Call) throws -> CommandResult {
        try pick(call, PresetRegistry.shared.motions, "motion", group: { [$0.group.rawValue, $0.group.name] }, name: \.name, words: { SearchText($0) }, use: { ("apply_motion", ["clip": one, "motion": .string($0)]) },
                 line: { "\($0.name) (\($0.group.name)\($0.whole ? ", whole clip" : "")\($0.timed ? ", \($0.duration.short) s\($0.whole ? " a round" : "")" : "")): \($0.about)" })
    }

    static func titles(_ call: Call) throws -> CommandResult {
        // (Captions have their designs from here, too.)
        let captions = Set(PresetRegistry.shared.titles.filter { $0.group == .caption }.map(\.name))
        return try pick(call, PresetRegistry.shared.titles, "title", group: { [$0.group.rawValue, $0.group.name] }, name: \.name, words: { SearchText($0) }, usual: { Words.title($0)?.name }, any: ["Clean Title", "Big Headline", "Cinematic"],
                 use: { captions.contains($0) ? ("add_captions", ["style": .string($0)]) : ("add_title", ["title": .string($0), "texts": ["<your words>"]]) },
                 line: { "\($0.name) (\($0.group.name), \($0.duration.short) s; texts: \($0.fields.map { "\($0.name)" }.joined(separator: ", "))): \($0.about)" })
    }

    static func stacks(_ call: Call) throws -> CommandResult {
        try pick(call, PresetRegistry.shared.stacks, "stack", group: { CustomStacks.isMine($0.id) ? ["mine", "saved"] : [] }, name: \.name, words: { SearchText($0) }, usual: { Words.stack($0)?.name }, use: { ("apply_stack", ["clip": one, "stack": .string($0)]) }, line: { s in
            let parts = s.effects.map { EffectRegistry.shared[$0.type]?.name ?? $0.type }.joined(separator: " + ")
            return CustomStacks.isMine(s.id) ? "\(s.name) (\(parts)), saved by the user" : "\(s.name) (\(parts)): \(s.about)"
        })
    }

    static func looks(_ call: Call) throws -> CommandResult {
        try pick(call, LookStore.shared.all, "look", group: { ($0.origin == .mine ? ["mine", "saved"] : []) + [$0.category] }, name: \.name, words: text, usual: { Words.look($0, asked: true)?.name }, use: { ("apply_look", ["clip": one, "look": .string($0)]) },
                 line: { "\($0.name) (\($0.category)\($0.origin == .mine ? ", saved by the user" : "")): \($0.about.isEmpty ? "" : $0.about + " ")\(ChimeraFX.describe($0))" })
    }

    private static func text(_ l: Look) -> SearchText { SearchText(l.name, id: l.id, about: l.about, groups: [l.category]) }

    /// The look that all of these words fit, like "warm vintage", and others that fit as well.
    static func looks(fitting words: String) -> [Look] {
        let q = SearchWords(words)
        guard !q.isEmpty, !Words.denies(words) else { return [] }
        // By whole words, and by how those of a name or longer ones begin: “art” isn't in Party Flash, and “on” is in half of what is told about them.
        func has(_ l: Look, _ w: String) -> Bool {
            let said = [w] + (SearchWords.other(w).map { [$0] } ?? [])
            func among(_ s: String, _ least: Int) -> Bool { Op.words(s).contains { x in said.contains { x == $0 || x == $0 + "s" || $0.count >= least && x.hasPrefix($0) } } }
            return w.count > 2 && (among(l.name, 3) || among("\(l.category) \(l.about)", 4))
        }
        return SearchText.ranked(LookStore.shared.all.map { ($0, text($0)) }, q).filter { l, fit in fit.found == q.count && q.list.allSatisfy { has(l, $0) } }.map(\.item)
    }

    static func easings() -> CommandResult {
        using(("animate", ["clip": one, "property": "scale", "from": 100, "to": 120, "ease": "easyEase"]), "Easings:\n" + Easing.all.map { "\($0.id): \($0.about)" }.joined(separator: "\n") + "\nOr a cubic bezier: \"0.2, 0.9, 0.1, 1\".", Easing.all.map(\.id))
    }
}
