import EditCore
import EditRender
import Foundation

extension Arg {
    static let settings = Arg("settings", .object, "Its settings, like {\"amount\": 40}", aliases: ["params", "values", "set", "options", "parameters"])
    static let preset = Arg("preset", .text, "One of its presets, or words like stronger, less noise", aliases: ["variant"])
    static let called = Arg("called", .text, "A name of its own, for expressions and commands", aliases: ["label", "rename", "title", "new_name", "display_name", "rename_to"])
}

extension Op {
    static let effectOps: [Op] = [
        Op("list_effects", .effects, .none, "Searches the library: effects, transitions, motions, titles, looks… Without a query it lists the names by category", [
            Arg("query", .text, "Words like \"old tape\", \"neon\", \"zoom\"", aliases: ["search", "q", "name", "filter", "text"]),
            Arg("kind", .choice(Library.kinds), "What to look through; effects without it", aliases: ["type", "what", "library"]),
            Arg("category", .text, "Only this category: color, blur, light, distort, stylize, paint, retro, print, glitch, y2k, trippy, key, time, frame", aliases: ["group"]),
        ], aliases: ["list_generators", "list_sounds", "list_stacks", "effects", "search_effects", "find_effect", "search", "library", "search_library", "find_effects"], order: ["query"], example: ["query": "old tape"], reading: { given, rest in
            // With a clip and nothing to look for it is about what that has on it.
            if given["query"] == nil, given["category"] == nil, given["kind"].map({ $0 == "effects" }) ?? true, let d = Effects.ofClip(rest) { throw d }
        }, run: Library.list),
        Op("describe_effect", .effects, .none, "All settings of an effect, generator or transition with their ranges, its presets, and an example", [
            .need("effect", .text, "Id or name", aliases: ["name", "id", "type", "transition", "generator"]),
        ], aliases: ["effect_info", "get_effect", "help_effect", "effect_help", "describe"], order: ["effect"], example: ["effect": "glow"], reading: { given, rest in
            let every = ["all", "every", "everything", "effects", "list", "*"].contains(given["effect"]?.text?.lowercased() ?? "")
            if given["effect"] == nil || every, !rest.keys.contains(where: { ["effectid", "effectname"].contains(Easing.key($0)) }), let d = Effects.ofClip(rest) { throw d }
            if every, let op = Op.find("list_effects") { throw Detour(op: op, args: [:], note: "describe_effect tells about one of them, so list_effects was used.") }
        }) { call in
            let word = try call.text("effect") ?? ""
            // One that is on a clip: what it is, and how it is set there.
            if let (k, e) = try Effects.there(word, call), let d = EffectRegistry.shared[e.type] {
                let own = d.allParams.compactMap { s in e.params[s.id].map { "\(s.id) \(Show.prop($0, s))" } }
                // (The example of the library would put it on once more. The value in this one is the one it has.)
                let one = d.params.first { $0.kind == .number && e.params[$0.id]?.keys.isEmpty ?? true }.map { [$0.id: (e.params[$0.id]?.value ?? $0.def).json] }
                let now = "\(Show.effect(e, k)) on \(k.label)\(e.enabled ? "" : ", switched off"): \(own.isEmpty ? "everything as it comes" : own.joined(separator: ", ") + (own.count < d.allParams.count ? ", the rest as it comes" : "")).\nset_effect changes it: \(Show.call("set_effect", .object(["clip": .string(k.id), "effect": .string(e.id)].merging(one.map { ["settings": .object($0)] } ?? ["enabled": true]) { a, _ in a })))"
                return CommandResult(now + "\n\nAs it comes:\n" + Library.describe(d).split(separator: "\n").filter { !$0.hasPrefix("example: ") }.joined(separator: "\n"), data: ["effect": .string(d.id), "id": .string(e.id), "clip": .string(k.id), "settings": .object(Dictionary(d.allParams.map { ($0.id, (e.params[$0.id]?.value ?? $0.def).json) }, uniquingKeysWith: { a, _ in a }))])
            }
            let d = try Effects.def(word, nil, "effect")
            return CommandResult(Library.describe(d), data: ["effect": .string(d.id), "settings": .object(Dictionary(d.allParams.map { ($0.id, $0.def.json) }, uniquingKeysWith: { a, _ in a }))])
        },
        Op("add_effect", .effects, .changes, "Puts a filter on clips: vhs, crt, filmGrain, oilPaint, comicBook, halftone, dither, digitalGlitch, glow, gaussianBlur, vignette, kaleidoscope and 260 more (list_effects). Colors: apply_look", [
            .clips, .need("effect", .text, "Id or name, like \"vhs\"", aliases: ["name", "type", "filter", "effect_name", "fx", "effects"]), .settings, .preset,
            Arg("mask", .text, "Id of a mask of the clip: the effect only works inside it"), .called, .comp,
        ], aliases: ["apply_effect", "effect", "add_filter", "apply_filter"], order: ["clip", "effect"], example: ["clip": "c1", "effect": "glow", "settings": ["amount": 60]], reading: { given, rest in
            Effects.named(&given, &rest)
            guard given["effect"] == nil else { return }
            var s = given["settings"].map(Call.unpacked)?.object ?? [:]
            func name(_ o: [String: JSON]) -> String? { o.keys.sorted().first { Effects.namers.contains(Easing.key($0)) && o[$0]?.text != nil } }
            // {"look": "vhs"}, {"settings": {"effect": "vhs", "mix": 50}}, {"settings": {"vhs": {"mix": 50}}}, {"vhs.mix": 50}
            if let n = name(s) { given["effect"] = s.removeValue(forKey: n); given["settings"] = .object(s) } else if let n = name(rest) { given["effect"] = rest.removeValue(forKey: n) }
            else if case let names = Effects.heads(s.merging(rest) { a, _ in a }).keys.filter({ !$0.isEmpty }).sorted(), !names.isEmpty { given["effect"] = .array(names.map(JSON.string)) }
        }, run: Effects.add),
        Op("set_effect", .effects, .changes, "Changes an effect that is on a clip, or switches it off and on", [
            .clips, Arg("effect", .text, "Its id (e5), type or name; the last one on the clip without it", aliases: ["name", "type", "effect_id", "effects", "filter", "filter_name", "filters", "fx"]), Arg("settings", .object, "\(Arg.settings.help); describe_effect lists them", aliases: Arg.settings.aliases), .preset,
            Arg("enabled", .flag, "false switches it off without removing it", aliases: ["on", "visible", "active"]), Arg("mask", .text, "Only inside this mask; \"none\" for everywhere"),
            Arg("at", .time, "Sets keyframes at this second of the clip instead"), .called, .comp,
        ], aliases: ["rename_effect", "update_effect", "edit_effect", "change_effect", "set_effect_params", "set_effect_settings"], order: ["clip", "effect"], example: ["clip": "c1", "effect": "glow", "settings": ["amount": 30]], reading: { given, rest in Effects.named(&given, &rest); Effects.clip(of: &given) }, run: Effects.set),
        Op("remove_effect", .effects, .changes, "Deletes an effect from clips. To switch it off for a while: set_effect", [
            .clips, Arg("effect", .text, "Its id, type or name; \"all\" for every effect", aliases: ["name", "type", "effect_id", "effects", "filter", "filter_name", "filters", "fx"]), .comp,
        ], aliases: ["delete_effect", "remove_effects", "clear_effects", "delete_effects"], order: ["clip", "effect"], example: ["clip": "c1", "effect": "glow"], reading: { given, _ in Effects.clip(of: &given) }, run: Effects.remove),
        Op("reorder_effects", .effects, .changes, "Changes the order effects work in: the first one gets the picture first", [
            .clip, .need("effect", .text, "Its id, type or name", aliases: ["name", "effect_id", "filter", "fx"]), .need("to", .text, "first, last, up, down, or a place counted from 1", aliases: ["position", "index", "place", "order"]), .comp,
        ], aliases: ["move_effect", "reorder_effect"], order: ["clip", "effect", "to"], example: ["clip": "c1", "effect": "e5", "to": "first"], reading: { given, rest in
            if given["effect"] == nil { if let k = rest.keys.sorted().first(where: { Effects.ids(rest[$0]) != nil }) { given["effect"] = rest.removeValue(forKey: k) } else if Effects.ids(given["clip"]) != nil { given["effect"] = given["clip"] } }
            Effects.clip(of: &given)
        }, run: Effects.reorder),
        Op("copy_effects", .effects, .changes, "Copies the effects of one clip to others", [
            .need("from", .clip, "The clip that has them", aliases: ["source", "clip", "from_clip"]), .need("to", .clips, "The clips that get them", aliases: ["targets", "target", "to_clips", "clips"]),
            Arg("effects", .text, "Only these; all without it", aliases: ["effect"]), Arg("replace", .flag, "Removes what the others had first"), Arg("properties", .flag, "Also copies position, scale, opacity, crop, volume, text style and so on", aliases: ["props", "attributes", "all"]), .comp,
        ], aliases: ["paste_effects", "copy_attributes", "paste_attributes", "copy_look"], order: ["from", "to"], example: ["from": "c1", "to": "c2, c3"], run: Effects.copy),
        Op("apply_stack", .effects, .changes, "Puts several effects that make one look together on clips (list_effects with kind stacks)", [
            .clips, .need("stack", .text, "Name of the stack", aliases: ["name", "preset", "type"]), Arg("replace", .flag, "Removes the effects they had first"), .comp,
        ], aliases: ["add_stack", "apply_effect_stack", "effect_stack"], order: ["clip", "stack"], example: ["clip": "all", "stack": "home video"], reading: { given, rest in
            guard let s = given["stack"]?.text, let op = Op.find("style"), let no = Effects.without(&rest) else { return }
            throw Detour(op: op, args: given.filter { $0.key != "stack" }.merging(["style": .string(s + no)]) { $1 }, note: "style knows how to leave a part of a stack out, so that was used.")
        }, run: Effects.stack),
        Op("style", .effects, .changes, "Gives clips a look or a movement in plain words: puts on what fits in the library", [
            .need("style", .text, "\"old camcorder\", \"dreamy, a bit warmer\", \"slow push in, VHS, snow\"", aliases: ["description", "words", "wish", "vibe", "like", "query"]),
            Arg("clip", .clips, "Which clips. Without it you only hear what fits", aliases: ["clips", "id", "ids", "target", "targets", "clip_id", "clip_ids"]),
            Arg("replace", .flag, "Removes the effects they had first"),
            Arg("exact", .flag, "Only what the library has by that name; for a whole sentence with other things in it"), .comp,
        ], aliases: ["restyle", "stylize", "apply_style", "add_style", "make_it_look"], order: ["clip", "style"], example: ["clip": "c1", "style": "old camcorder, slow push in"], reading: { given, rest in
            if let s = given["style"]?.text, let no = Effects.without(&rest) { given["style"] = .string(s + no) }
        }, run: Style.run),
        Op("list_looks", .effects, .none, "The color grades (ChimeraFX looks): ours and the ones the user saved", [Arg("query", .text, "Words or a category", aliases: ["search", "category", "filter"])],
           aliases: ["looks", "luts", "list_luts", "grades"], order: ["query"]) { try Library.looks($0) },
        Op("apply_look", .effects, .changes, "Changes the colors of clips, with a look or by simple values. Filters like VHS: add_effect", [
            .clips, Arg("look", .value, "Name of a look (list_effects: looks), path of a .cube file, or a look as JSON", aliases: ["name", "preset", "lut", "json", "style", "grade", "look_name", "filter", "type", "mood", "color_grade", "theme"]),
            Arg("strength", .number, "How much of it shows, 0 to 100 %", aliases: ["amount", "intensity", "mix", "opacity"]),
            Arg("exposure", .number, "Without a look, or to change it: -100 darker to 100 brighter; 50 is one stop", aliases: ["brightness"]), Arg("contrast", .number, "-100 to 100"), Arg("saturation", .number, "-100 gray to 100"),
            Arg("temperature", .number, "-100 cold to 100 warm", aliases: ["warmth", "temp"]), Arg("teal_orange", .number, "0 to 100: skin warm, shadows teal", aliases: ["teal"]), Arg("fade", .number, "0 to 100: lifted, washed-out blacks", aliases: ["matte"]),
            Arg("grain", .number, "0 to 100: film grain"), Arg("vignette", .number, "0 to 100: darker corners"), Arg("glow", .number, "0 to 100: soft light around bright parts", aliases: ["bloom"]),
            Arg("black_white", .flag, "Black and white", aliases: ["bw", "grayscale", "monochrome", "black_and_white"]), .comp,
        ], aliases: ["add_look", "color_grade", "grade", "apply_grade", "set_look", "apply_lut", "color_correct"], order: ["clip", "look"], example: ["clip": "all", "exposure": 15, "contrast": 15, "temperature": 20], reading: { given, rest in
            try Effects.beside(&given, &rest)
            guard let k = rest.keys.first(where: { ["settings", "params", "parameters", "options"].contains(Easing.key($0)) }), let o = rest[k].map({ Call.unpacked($0) })?.object else { return }
            rest[k] = nil
            let op = Op.find("apply_look")
            for (n, v) in o { if let a = op?.arg(n) { given[a.name] = given[a.name] ?? v } else { rest[n] = rest[n] ?? v } }
        }, run: Effects.look),
    ]

    static let maskOps: [Op] = [
        Op("add_mask", .effects, .changes, "Shows only a part of a clip, or limits an effect to it. Sizes and places are in percent of the clip's picture", [
            .clips, Arg("shape", .choice(["ellipse", "rectangle", "path"]), "", aliases: ["type", "kind", "form"]), Arg("center", .value, "Middle of the mask, like \"50%, 40%\"", aliases: ["position", "pos"]),
            Arg("size", .value, "Width and height, like \"40%, 60%\"", aliases: ["scale", "radius"]), Arg("feather", .number, "Soft edge in pixels", aliases: ["softness", "blur"]), Arg("rotation", .number, "Degrees"), Arg("round", .number, "Rounded corners of a rectangle, 0 to 100 %"),
            Arg("inverted", .flag, "Hides the inside instead", aliases: ["invert", "inverse"]), Arg("mode", .choice(Mask.Mode.allCases.map(\.rawValue)), "How it adds to other masks"),
            Arg("effect", .text, "Limits this effect of the clip to the mask; the picture stays whole", aliases: ["for_effect"]), Arg("path", .value, "Corners for a path, like [[10, 10], [90, 20], [50, 90]]", aliases: ["points", "outline"]), .comp,
        ], aliases: ["mask", "create_mask", "add_masks"], order: ["clip", "shape"], example: ["clip": "c1", "shape": "ellipse", "size": "60%, 80%", "feather": 80], reading: { given, rest in
            Effects.clip(of: &given)
            guard let b = Effects.box(&rest) else { return }
            (given["center"], given["size"], given["shape"]) = (b.center, b.size, given["shape"] ?? "rectangle")
        }, run: Effects.addMask),
        Op("set_mask", .effects, .changes, "Changes a mask: center, size, feather, rotation, round, expansion, opacity, inverted, mode, enabled", [
            .clip, Arg("mask", .text, "Its id or name; the first one without it", aliases: ["name", "id_of_mask", "mask_id"]), Arg("set", .object, "What to change, like {\"feather\": 120}", aliases: ["settings", "values", "props"]), .comp,
        ], aliases: ["update_mask", "edit_mask"], order: ["clip", "mask"], example: ["clip": "c1", "set": ["feather": 120, "inverted": true]], reading: { given, rest in
            var set = given["set"].map { Call.unpacked($0) }?.object ?? [:]
            guard let b = Effects.box(&rest) ?? Effects.box(&set) else { return }
            (set["center"], set["size"]) = (b.center, b.size)
            given["set"] = .object(set)
        }, run: Effects.setMask),
        Op("remove_mask", .effects, .changes, "Takes a mask off clips", [.clips, Arg("mask", .text, "Its id or name; all without it", aliases: ["name", "mask_id", "shape", "type"]), .comp],
           aliases: ["delete_mask", "clear_masks", "remove_masks"], order: ["clip", "mask"], example: ["clip": "c1"], run: Effects.removeMask),
        Op("set_matte", .effects, .changes, "Shows a clip only where another one is, like video inside letters. The other clip isn't drawn itself", [
            .clip, .need("by", .text, "The clip that gives the shape; \"none\" removes it", aliases: ["matte", "source", "with", "shape", "through", "matte_clip"]),
            Arg("kind", .choice(["alpha", "luma"]), "alpha: its shape; luma: its brightness", aliases: ["type", "mode"]), Arg("inverted", .flag, "Shows it everywhere else instead", aliases: ["invert"]), .comp,
        ], aliases: ["matte", "track_matte", "add_matte", "clip_to"], order: ["clip", "by"], example: ["clip": "c1", "by": "c4"], run: Effects.matte),
    ]
}

/// Commands about effects, looks, masks and mattes.
public enum Effects {
    /// What is asked about the effects of a clip, get_clip answers.
    static func ofClip(_ rest: [String: JSON]) -> Detour? {
        guard rest.keys.contains(where: Finder.isClip), let look = Op.find("get_clip") else { return nil }
        return Detour(op: look, args: rest, note: "A clip was named, so get_clip was used: it shows the effects on it with their settings. Without a clip list_effects shows the library.")
    }

    /// An effect on the timeline: "e11", or a name with the “clip” it is on beside it.
    static func there(_ word: String, _ call: Call) throws -> (Clip, Effect)? {
        let isID = word.range(of: #"^e\d+$"#, options: .regularExpression) != nil, beside = call.rest.filter { Finder.isClip($0.key) || Easing.key($0.key).hasPrefix("project") }, clip = beside.first { Finder.isClip($0.key) }
        guard isID || clip != nil, let look = Op.find("get_clip"), let c = try? Call(look, ["clip": "all"].merging(beside) { $1 }, engine: call.engine, who: call.who, draft: call.draft), let p = try? c.project() else { return nil }
        let all = isID ? p.comps.flatMap(\.clips) : try c.finder(p).clips(clip?.value ?? "all")
        _ = call.takeRest(beside.keys.contains)
        if let hit = all.lazy.compactMap({ k in Finder.effect(word, k).map { (k, $0) } }).first { return hit }
        if !isID, let k = all.first { call.warn("\(Finder.some(all, 4)) \(all.count == 1 ? "has" : "have") no “\(word)”, so this is what the library says.\(all.count == 1 && !k.effects.isEmpty ? " It has: \(k.effects.map { Show.effect($0, k) }.joined(separator: ", "))." : "")") }
        return nil
    }

    static func known(_ kinds: Set<EffectDef.Kind>?) -> [EffectDef] { EffectRegistry.shared.all.filter { kinds?.contains($0.kind) ?? true } }

    /// Tools that change nothing until something is set.
    static let idle: Set<String> = ["colorAdjust", "colorWheels", "curves", "levels", "hueSaturation", "channelMixer", "lut", "equalizer"]
    /// Nothing was set in it, or it has no picture whose colors it could take.
    static func isIdle(_ e: Effect) -> Bool { e.type == "colorMatch" ? e.params["from"]?.value.text.isEmpty ?? true : idle.contains(e.type) && e.params.keys.allSatisfy { $0 == "mix" } }
    /// Another picture of the project, for an effect that takes something from one.
    static func model(for k: Clip, _ p: Project, _ c: Comp) -> MediaItem? {
        let own = c.clips.lazy.compactMap { o in o.media == k.media ? nil : p.item(o.media) }.first { $0.kind != .audio }
        return own ?? p.media.first { $0.id != k.media && $0.kind != .audio }
    }
    /// What makes an effect do something that changes nothing yet. nil for all others.
    private static func start(_ e: Effect?, on k: Clip, _ p: Project, _ c: Comp) -> [String: JSON]? {
        guard let e, isIdle(e) else { return nil }
        if e.type == "colorMatch" { return ["settings": ["from": model(for: k, p, c).map { .string($0.id) } ?? "<another file>"]] }
        if e.type == "lut" { return ["settings": ["file": "<full path of a .cube file>"]] }
        return EffectRegistry.shared[e.type]?.presets.first.map { ["preset": .string($0.name)] }
    }
    /// What these draw lies around a picture.
    private static let around: Set<String> = ["dropShadow", "longShadow", "outline"]

    /// The effect a word stands for. `over` is the clip it is for.
    static func def(_ name: String, _ kinds: Set<EffectDef.Kind>?, _ what: String, over k: Clip? = nil, note: ((String) -> Void)? = nil) throws -> EffectDef {
        let key = Easing.key(name), all = known(kinds), cuts = kinds == [.transition]
        // Rain and stars are pictures of their own, a lower third is a title and a fade a movement, whatever is tagged with them.
        let own = !cuts && (Words.known(name, [.generator]) != nil || ["lowerthird", "lowerthirds", "caption", "title", "headline", "words", "label", "countdown", "fade", "intro", "bounce", "bounces", "bouncing"].contains(key))
        // (Who asks for something cinematic wants to see it, and not a tool for it.)
        func tagged(_ kinds: Set<EffectDef.Kind>?, note: ((String) -> Void)? = nil) -> EffectDef? {
            let hits = own || common.contains(key) ? [] : known(kinds).filter { ($0.kind == .audio || !idle.contains($0.id)) && $0.tags.contains { Easing.key($0) == key } }
            if let d = hits.first(where: { Op.words($0.name).contains(key) }) ?? hits.first { note?("There is no \(what) called “\(name)”, so “\(d.name)” was taken, which has to do with it.\(hits.count > 1 ? " Others that do: \(hits.filter { $0.id != d.id }.prefix(4).map(\.id).joined(separator: ", "))." : "")"); return d }
            return nil
        }
        // An echo on a clip without sound is one of its picture.
        let pictures = (kinds ?? [.filter]).intersection([.filter, .generator]), fit: Set<EffectDef.Kind>? = pictures.contains(.filter) ? k.flatMap { $0.kind == .audio ? [.audio] : $0.kind.hasAudio ? nil : pictures } : nil
        // (By its own name it is what it is, though: VHS isn't taken for a sound because the clip is one.)
        if let d = Words.known(name, fit ?? kinds) ?? (fit == [.audio] ? Words.preset(name, [.audio]) : nil) ?? all.first(where: { Easing.key($0.id) == key || Easing.key($0.name) == key }) { return d }
        // (“Slight zoom in” is about the same as “zoom in”.)
        if let a = Habits.advice(name, instead: what) ?? Words.portion(name, { Habits.advice($1, instead: what) != nil }).flatMap({ Habits.advice($0.of, instead: what) }) ?? (what == "effect" ? thing(name, k) : nil) { throw CommandError("There is no \(what) “\(name)”. \(a)") }
        if kinds == [.generator], isFade(name) { throw CommandError("“\(name)” is no generator: a fade needs no clip of its own.\(fade(name))") }
        let turned = Words.turned(name, fit ?? kinds, note: note)
        if cuts, let turned { return turned }
        // Something else that is really called that goes before what only has to do with the word, and that before what only sounds like it.
        // (At a cut any transition that has to do with it is nearer than a clip or an effect of that name.)
        // (A look or a stack is nothing for a song, and nothing there is what only has to do with the word in pictures: “distorted” is no Flatbed Scan.)
        let heard = fit == [.audio], mine = cuts ? "add_transition" : kinds == [.generator] ? "add_generator" : "add_effect"
        if heard {
            if let d = turned ?? tagged(fit, note: note) ?? Words.find(name, kinds: fit, note: note) { return d }
            if Op.words(name).count == 1, let d = EffectRegistry.shared.ranked(name, kinds: fit).first(where: { $0.score > 5 })?.def { note?("There is no \(what) called “\(name)”, so “\(d.name)” was taken."); return d }
        }
        let place = Words.place(name, except: mine, onto: k != nil).flatMap { heard && $0.command != "apply_motion" ? nil : $0 }
        let elsewhere = place.map { Elsewhere(place: $0, description: "There is no \(what) “\(name)”. \($0.hint)") }
        if let elsewhere, place?.sure ?? false, kinds != nil, !cuts { throw elsewhere }
        if let d = turned ?? tagged(fit ?? kinds, note: note) ?? (fit == nil ? nil : Words.known(name, kinds) ?? (heard ? nil : tagged(kinds))) { return d }
        if let elsewhere { throw elsewhere }
        if !heard, let d = Words.find(name, kinds: kinds, note: note) { return d }
        if all.isEmpty { throw CommandError("There are no \(what)s in this version.") }
        // (Of what this clip can have.)
        let some = fit == nil ? all : known(fit), like = EffectRegistry.shared.search(name, kinds: fit ?? kinds).prefix(6).map(\.id)
        let usual = kinds == [.transition] ? " Often used: crossfade, dipToColor, wipe, slide, push, zoomThrough, whipPan, glitchCut, lightLeakCut, flashCut. All of them: \(Show.call("list_effects", ["kind": "transitions"]))." : " Look for others: \(Show.call("list_effects", kinds == [.generator] ? ["kind": "generators"] : heard ? ["kind": "sounds"] : [:]))."
        let list = some.count <= 24 && (!heard || like.isEmpty) ? " There are: \(some.map(\.id).joined(separator: ", "))." : (like.isEmpty ? usual : " These may fit: \(like.joined(separator: ", ")).")
        throw CommandError("There is no \(heard ? "sound effect" : what) “\(name)”.\(common.contains(key) ? "" : Words.meant(name, some.map(\.name) + some.map(\.id)))\(list)")
    }

    /// What no effect makes, by its names, with the command that does and what that has to know. (The names are tags of effects, too: “text” was an Inner Glow,
    /// “music” a flash and “transition” a Film Burn.)
    private static let things: [(names: Set<String>, command: String, arg: String, value: JSON, about: String)] = [
        (["text", "texts", "writing", "emoji", "emojis"], "add_text", "text", "<your words>", "Words over a picture are a clip of their own"),
        (["music", "song", "songs", "soundtrack", "audio", "sound", "sounds", "sfx", "bgm", "backgroundmusic"], "add_clip", "media", "<the sound file>", "Music and sounds are clips of their own"),
        (["photo", "photos", "picture", "pictures", "image", "images", "video", "footage", "clip", "broll", "logo", "gif", "pictureinpicture", "pip"], "add_clip", "media", "<the file>", "A picture or video over another one is a clip of its own"),
        (["transition", "transitions"], "add_transition", "transition", "crossfade", "What joins two clips is a transition"),
        (["motion", "motions", "animation", "animations", "movement", "movements"], "apply_motion", "motion", "fade in", "A movement is a motion"),
        (["spedup", "speedup", "fast", "faster"], "set", "speed", 2, "How fast it plays is a property of the clip"),
        (["slow", "slower", "slowdown", "sloweddown"], "set", "speed", 0.5, "How fast it plays is a property of the clip"),
        (["flip", "flipped"], "set", "flip", "horizontal", "Mirroring the picture is a property of the clip"),
        (["screen", "multiply", "colordodge", "colorburn", "lineardodge", "linearburn", "softlight", "hardlight", "vividlight", "linearlight", "pinlight", "hardmix", "exclusion"], "set", "blend", "screen", "How a clip mixes with what lies below it is a property of the clip"),
        (["freeze", "freezeframe", "freezing", "stillframe"], "freeze_frame", "duration", 1.5, "A frame that stands still for a while is made of the clip itself"),
    ]

    private static func kind(_ name: String) -> (names: Set<String>, command: String, arg: String, value: JSON, about: String)? {
        let k = Op.words(name).filter { !["add", "a", "an", "the", "new", "effect", "effects", "overlay"].contains($0) }.joined()
        return things.first { $0.names.contains(k) }
    }

    /// “Black background”, “white box” and “background #202020”: the color that is to lie behind. (Such words are tags of effects that take one away.)
    private static func backing(_ name: String) -> String? {
        func cut(_ s: String, _ words: String) -> String { s.replacingOccurrences(of: "(?i)(?<!\\w)(\(words))(?!\\w)", with: " ", options: .regularExpression) }
        let bare = cut(name, "background|backdrop|box|bg"), clear = cut(bare, "semi|semi-?transparent|transparent|translucent")
        let c = cut(clear, "an?|the|solid|plain|colou?r|coloured|colored|with|behind|in|of|text|words?").split(separator: " ").joined(separator: " ")
        guard bare != name, Settings.isColor(.string(c)), let color = Read.color(.string(c)) else { return nil }
        return clear == bare || color.a < 1 ? c : color.hex + "A6"
    }

    /// The call that brings such a thing to a clip.
    private static func thing(_ name: String, _ k: Clip?) -> String? {
        if k?.kind == .text, kind(name)?.command == "add_text", let k { return "What \(k.label) says is changed by \(Show.call("set", ["clip": .string(k.id), "text": "<the new words>"])). Effects for it: \(Show.call("list_effects", ["query": "glow"]))." }
        let clip = JSON.string(k?.id ?? "<the clip>"), time: [String: JSON] = k.map { ["at": .number($0.start), "duration": .number($0.duration)] } ?? [:]
        if let c = backing(name), let k {
            if k.kind == .text { return "To put a color behind the words: \(Show.call("set", ["clip": clip, "set": ["boxColor": .string(c)]]))." }
            if k.kind == .adjustment { return "The color behind all clips: \(Show.call("update_project", ["background": .string(c)]))." }
            // (Of a picture it can be said that it has one, or that it is to get one.)
            if k.kind.isVisual, ["black", "white"].contains(c), !Op.words(name).contains("box") {
                let key = c == "black" ? Show.call("add_effect", ["clip": clip, "effect": "removeBlack"]) : Show.call("add_effect", ["clip": clip, "effect": "colorKey", "preset": "White Paper"])
                return "To take \(c) out of the picture: \(key).\(k.lane > 0 ? "" : " To put \(c) behind the clip: \(Show.call("add_solid", .object(["color": .string(c), "lane": .num(k.lane - 1)].merging(time) { a, _ in a }))).")"
            }
        }
        if ["background", "backdrop"].contains(Easing.key(name)) {
            if k?.kind == .audio { return "A sound in the background is a quiet one: \(Show.call("set", ["clip": clip, "volume": 25]))." }
            if k?.kind == .text { return "To put a color behind the words: \(Show.call("set", ["clip": clip, "set": ["boxColor": "navy"]]))." }
            // (Under lane 1 it would go between the clips of the main lane, and under others nobody knows whether there is room.)
            return "To blur what lies behind a person: \(Show.call("add_effect", ["clip": clip, "effect": "backgroundBlur"])).\((k?.lane ?? 0) > 0 ? "" : " To put a color behind the clip: \(Show.call("add_solid", .object(["color": "navy", "lane": .num((k?.lane ?? 0) - 1)].merging(time) { a, _ in a }))).")"
        }
        guard let t = kind(name) else { return nil }
        if let k {
            if k.kind == .audio && t.arg == "blend" || [.audio, .adjustment].contains(k.kind) && t.arg == "flip" { return nil }
            if t.command == "freeze_frame", ![.video, .comp].contains(k.kind) { return "\(k.label) is \(k.article) clip: only videos and groups have frames to hold." }
            if t.arg == "speed", !k.kind.hasSourceTime { return "\(k.label) is \(k.article) clip: only video, sound and nested compositions have a speed. Change its “duration” instead." }
        }
        var args = [t.arg: t.value]
        switch t.command {
        case "add_text": args.merge(time) { a, _ in a }
        case "add_clip": if t.names.contains("photo") { args.merge(["at": .number(k?.start ?? 0), "lane": .num(max(0, k?.lane ?? 0) + 1), "scale": 32, "position": "bottom right"]) { a, _ in a } }
        case "freeze_frame": args.merge(["clip": clip, "at": .number(k.map { ($0.start + $0.duration / 2).rounded() } ?? 1)]) { a, _ in a }
        default: args.merge(["clip": clip].merging(t.arg == "blend" ? ["blend": .string(name)] : [:]) { a, _ in a }) { $1 }
        }
        return "\(t.about): \(Show.call(t.command, .object(args))).\(t.names.contains("song") ? " What changes a sound: \(Show.call("list_effects", ["kind": "sounds"]))." : t.names.contains("flip") ? " Between two clips it is a transition: \(Show.call("add_transition", ["clip": clip, "transition": "Flip"]))." : "")"
    }

    /// {"effect": "transition", "settings": {"type": "fade"}}: what the other command has to know stands beside it, so that one does it.
    private static func brought(_ name: String, _ settings: [String: JSON], _ call: Call) -> Detour? {
        guard let t = kind(name), let a = Op.find(t.command)?.arg(t.arg), t.command != "add_text" || (try? call.finder(call.project()).editable())?.contains(where: { $0.kind == .text }) != true else { return nil }
        guard let hit = settings.filter({ k, v in v.text?.isEmpty == false && a.answers(to: Easing.key(k)) && !Finder.isClip(k) }).min(by: { (a.rank(Easing.key($0.key)) ?? 99, $0.key) < (a.rank(Easing.key($1.key)) ?? 99, $1.key) }) else { return nil }
        var more = settings
        more[hit.key] = .null
        more.merge([t.arg: hit.value, "settings": .null]) { _, b in b }
        // (“clip” is the file for add_clip.)
        if t.command == "add_clip" { more.merge(["clip": .null, "over": call["clip"] ?? .null]) { _, b in b } }
        if ["pip", "pictureinpicture", "logo"].contains(Easing.key(name)) { more.merge(["scale": 32, "position": "bottom right"]) { a, _ in a } }
        return call.handed(to: t.command, without: "effect", more, "“\(name)” is no effect. \(t.about), so \(t.command) was used.")
    }

    /// How it is without a preset.
    private static let plain: Set<String> = ["default", "defaults", "standard", "normal", "none", "original", "reset"]
    /// Words that fit anything: what they are found in says nothing about what is meant.
    static let vague: Set<String> = Set(Read.degrees.keys).union(["more", "less", "very", "little", "bit", "old", "new", "dark", "bright", "good", "bad", "nice", "real", "full", "fine", "thin", "thick", "long", "short", "one", "two", "only", "own", "all", "other", "again", "color", "colors", "colour", "colours"])
    /// Those, and what is said of whole videos. No effect is meant by one of them alone, whatever is tagged with it.
    static let common = vague.union(["hard", "bold", "fast", "slow", "clean", "clear", "smooth", "even", "flat", "rich", "deep", "modern", "classic", "minimal", "simple", "elegant", "professional", "aesthetic", "artistic",
                                     "day", "happy", "sad", "cool", "fun", "funny", "city", "people", "display", "edit", "loop", "overlay"])

    /// The words of a preset's name, or of what somebody writes there, without those that every one of the effect's presets could have: “light blur” of a blur is “Light”.
    private static func telling(_ name: String, _ d: EffectDef) -> [String] {
        let own = Set(Op.words(d.name) + Op.words(d.id) + ["a", "an", "the", "and", "of", "with", "look", "style", "effect", "preset", "mode"])
        return Op.words(name).filter { !own.contains($0) }
    }

    private static func called(_ name: String, _ d: EffectDef) -> EffectPreset? {
        let k = Easing.key(name), w = telling(name, d)
        return d.presets.first { Easing.key($0.id) == k || Easing.key($0.name) == k } ?? (w.isEmpty ? nil : d.presets.first { telling($0.name, d) == w })
    }

    /// The one preset with all of these words in its name: "trackingError" is “Tracking Trouble”. With only some of them it can be the opposite: small dots are not “Giant Dots”.
    private static func like(_ name: String, _ d: EffectDef) -> EffectPreset? {
        let w = telling(name, d).filter { !["very", "too", "error", "errors"].contains($0) }
        guard w.contains(where: { $0.count > 2 && !vague.contains($0) }) else { return nil }
        // (“Golden” is gold, but no rain is in “Rainbow”.)
        func same(_ a: String, _ b: String) -> Bool { ["", "s", "es", "ed", "ing", "en", "y"].contains { a == b + $0 || b == a + $0 } }
        let fits = d.presets.filter { p in let names = Op.words(p.name); return w.allSatisfy { x in names.contains { same($0, x) } } }
        return fits.count == 1 ? fits[0] : nil
    }

    /// Words in “preset” that are no preset but say how the effect should be: "strong tracking errors", "heavy grain", "radius 20", "black_white". All of that was
    /// dropped, and the tape was as it comes; nine of nine that wanted strong errors on it ended there.
    /// - Parameter given: What was said about its settings beside that. It goes first.
    /// - Parameter now: What an effect that is there has: “more” and “less” are meant from that.
    /// - Parameter old: That effect, so that undo doesn't have to take it off.
    /// - Returns: The preset that is meant, or settings, and what to say about it.
    static func meant(_ name: String, _ d: EffectDef, _ given: [String: JSON], now: [String: Prop]? = nil, on clip: JSON, old: ID? = nil, _ call: Call) -> (preset: String?, settings: [String: JSON], said: String)? {
        let k = Easing.key(name), w = telling(name, d)
        guard called(name, d) == nil, k.count > 1, !plain.contains(k) else { return nil }
        let set = Set(given.compactMap { Settings.named($0.key, $0.value, d)?.id })
        func read(_ values: [String: JSON], _ said: String? = nil) -> (preset: String?, settings: [String: JSON], said: String)? {
            func tell(_ v: JSON, _ s: ParamSpec) -> String { if case .number(let n) = v { return s.describe(.number(n)) } else { return v.text ?? "" } }
            let left = values.filter { !set.contains($0.key) }, all = left.sorted { $0.key < $1.key }.compactMap { n, v in d.param(n).map { "\(n) \(tell(v, $0))" } }
            if left.isEmpty { return (nil, [:], "“\(name)” is no preset of \(d.name), and \(Read.list(values.keys.sorted().map { "“\($0)”" })) \(values.count == 1 ? "was" : "were") given beside it, so that is what counts.") }
            return (nil, left, said ?? "“\(name)” is no preset of \(d.name), so it was read as \(Read.list(all)).")
        }
        if ["blackwhite", "blackandwhite", "bw", "bandw", "mono", "monochrome", "grayscale", "greyscale", "gray", "grey", "colorless", "nocolor", "nocolors", "nocolour", "nocolours"].contains(k), let s = d.param("saturation"), s.kind == .number {
            let none = s.def.number == 0 ? min(0, s.range?.lowerBound ?? 0) : 0
            let gray = Show.call("add_effect", ["clip": clip, "effect": "blackWhite"]), when = "For black and white and nothing else"
            return read(["saturation": .number(none)], "“\(d.name)” has no preset “\(name)”, so its “saturation” is \(none.short)%: \(d.id == "selectiveColor" ? "only the color it is set to turns gray" : "it has no colors").\(old.map { " \(when): \(Show.call("remove_effect", ["clip": clip, "effect": .string($0)])), then \(gray)." } ?? call.otherwise(when, gray))")
        }
        if let p = Words.portion(name, { Words.hue.contains($1) }), let s = ["saturation", "color"].lazy.compactMap(d.param).first(where: { $0.kind == .number }) { return read([s.id: .string(p.how)], "") }
        // (Dots are what a halftone is made of: “small dots” is that, and small.)
        if let p = Words.portion(name, [d.kind]), Words.known(p.of, [d.kind])?.id == d.id, Words.about(p.of, d) == nil { return meant(p.how, d, given, now: now, on: clip, old: old, call) }
        let how = Op.words(name).filter { !["edge", "edges", "border", "borders"].contains($0) }.joined(separator: " ")
        if Op.words(how).contains(where: { ["soft", "softer"].contains($0) }), Read.degree(how) != nil || Read.change(how) != nil, let s = Settings.softness(d, edges: how != Op.words(name).joined(separator: " ")) { return read([s.id: .string(how)], "") }
        // Nothing but how much of it is about its main setting: "strong" of what is usual, "stronger" of what is there.
        let by = Read.change(name) ?? Read.degree(name)?.times ?? 1
        // (A tool that changes nothing yet has nothing to be more or less of.)
        if by != 1, idle.contains(d.id), now == nil, given.isEmpty { return nil }
        if by != 1, !idle.contains(d.id), Finder.pick(name, d.allParams) == nil, let s = measured(name, by < 1, d) {
            // (The fewer steps are left and the nearer its threshold is to 0 dB, the stronger it is. What goes both ways from 0 has no “more” that others could read.)
            let was = (now?[s.id]?.value ?? s.def).number, isTurned = s.id == "steps" || s.id == "threshold" && was < 0
            if s.id == "steps" || Read.change(name) != nil && s.def.number != 0 && s.range?.lowerBound ?? 0 < 0 && !Op.words(name).contains(where: { ["higher", "lower"].contains($0) }) { return read([s.id: .number((was * (isTurned ? 1 / by : by)).rounded())]) }
            return read([s.id: .string(name)], "")
        }
        if Settings.isColor(.string(name)), case let colors = d.params.filter({ $0.kind == .color }), colors.count == 1 { return read([colors[0].id: .string(name)], "“\(d.name)” has no preset “\(name)”, so it was read as its color, “\(colors[0].id)”.") }
        if let r = much(name, d).flatMap({ read($0) }) ?? counted(name, d).flatMap({ read($0) }) { return r }
        if let s = Style.settings(name, of: d, now: now), var r = read(s.values) {
            if !s.left.isEmpty { r.said += " \(Read.list(s.left.map { "“\($0)”" })) \(s.left.count == 1 ? "was" : "were") left out." }
            return r
        }
        // "large radius"
        if let s = d.params.first(where: { $0.kind == .number && [Easing.key($0.id), Easing.key($0.name)].contains(w.last ?? "") }), case let how = w.dropLast().joined(separator: " "), Read.degree(how) != nil || Read.change(how) != nil { return read([s.id: .string(how)]) }
        if !Op.words(name).contains(where: { ["no", "without", "less", "not", "never", "un", "non"].contains($0) }), let p = like(name, d) { return (p.name, [:], "“\(d.name)” has no preset “\(name)”, so “\(p.name)” was taken.") }
        guard let v = grade(name, d) else { return nil }
        if now == nil { return read(v.mapValues { .number($0) }) }
        return (nil, v.mapValues { .string("\($0 < 0 ? "-" : "+")=\(abs($0).short)") }, "“\(name)” is no preset of \(d.name), so \(Read.list(v.sorted { $0.key < $1.key }.map { "“\($0.key)” was changed by \($0.value.short)" })).")
    }

    /// A value for an example that can be seen or heard, and isn't much.
    private static func seen(_ s: ParamSpec) -> Double { s.unit == .percent ? 20 : s.unit == .degrees ? 90 : s.unit == .decibels ? 4 : 0.5 }

    /// “Warmer” and “more contrast”, as settings of a tool for colors. (A look counts 50 for one stop.)
    private static func grade(_ words: String, _ d: EffectDef) -> [String: Double]? {
        guard idle.contains(d.id), let all = values(in: words)?.of, !all.isEmpty, all.allSatisfy({ d.param($0.key)?.kind == .number && $0.value.double != nil }) else { return nil }
        return all.reduce(into: [:]) { $0[$1.key] = ($1.value.double ?? 0) / ($1.key == "exposure" ? 50 : 1) }
    }

    /// The setting that “strong” or “small” is about. (Small dots are no faint ones.)
    private static func measured(_ word: String, _ less: Bool, _ d: EffectDef) -> ParamSpec? {
        let isSize = !Set(Op.words(word)).isDisjoint(with: ["tiny", "small", "smaller", "big", "bigger", "large", "larger", "huge", "giant"])
        // (In percent it can be the size of what stays clear, as in a vignette.)
        if isSize, let s = d.param("size"), s.unit == .px || d.kind == .generator { return s }
        let s = (less ? Settings.whole(d) : nil) ?? Settings.main(d)
        return isSize && s?.id == "mix" ? nil : s
    }

    /// Only how much of it: "strong", "subtle". That goes to the setting that makes it more or less.
    private static func much(_ name: String, _ d: EffectDef) -> [String: JSON]? {
        let word = telling(name, d).joined(separator: " ")
        guard let degree = Read.degree(word), degree.times != 1, !idle.contains(d.id), Finder.pick(word, d.allParams) == nil,
              let s = measured(word, degree.times < 1, d), s.kind == .number, !s.integer, s.def.number >= 0,
              let v = try? Read.value(.string(word), s, old: s.def, Read.Scene(frame: .zero), note: { _ in }), v != s.def else { return nil }
        return [s.id: .number(v.number)]
    }

    /// A setting and its value: "radius 20", "8 segments", "amount: 40%".
    private static func counted(_ name: String, _ d: EffectDef) -> [String: JSON]? {
        let s = name.trimmingCharacters(in: .whitespaces), number = #"[-+]?\d+(\.\d+)?\s?(%|px|°|x)?"#, word = #"[A-Za-z][A-Za-z _]*"#
        guard s.range(of: "^(\(word)\\s*[ :=]\\s*\(number)|\(number)\\s+\(word))$", options: .regularExpression) != nil, let n = s.range(of: number, options: .regularExpression) else { return nil }
        let value = JSON.string(s[n].trimmingCharacters(in: .whitespaces)), rest = s.replacingCharacters(in: n, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " :="))
        return Settings.named(rest, value, d).map { [$0.id: value] }
    }

    /// “black_white” beside "effect": "grain" is no preset of that but something of its own: the call that puts it on.
    private static func apart(_ name: String, from d: EffectDef, on clip: JSON) -> String? {
        guard d.kind == .filter else { return nil }
        let own = Words.known(name, [.filter, .audio])?.id, look = own == nil ? Words.look(name)?.name : nil
        guard let id = own ?? look, id != d.id else { return nil }
        return "“\(name)” is \(look == nil ? "an effect" : "a look") of its own: \(Show.call(look == nil ? "add_effect" : "apply_look", ["clip": clip, look == nil ? "effect" : "look": .string(id)]))."
    }

    static func preset(_ name: String, _ d: EffectDef, new: Bool = false, on clip: JSON, as id: ID? = nil, _ call: Call) throws -> EffectPreset {
        let k = Easing.key(name)
        if let p = called(name, d) { return p }
        // How it is without one.
        if plain.contains(k) { return EffectPreset("Default", [:]) }
        if d.presets.isEmpty {
            let own = d.allParams.map(\.id)
            call.warn("“\(d.name)” has no presets, so “\(name)” was left out.\(own.isEmpty ? "" : " It has settings: \(own.joined(separator: ", ")).")\(apart(name, from: d, on: clip).map { " " + $0 } ?? "")")
            return EffectPreset("Default", [:])
        }
        // Its own name again means it as it comes. And a new effect was wanted in any case.
        if new || telling(name, d).isEmpty {
            // ("fade to black" says a color, too, and that counts more than the one of a preset. So the transition gets its own name.)
            let first = JSON.string(d.presets[0].name), way = d.kind == .transition ? call.again(["preset": first, "transition": .string(d.id)]) : Show.call("set_effect", ["clip": clip, "effect": .string(id ?? d.id), "preset": first])
            call.warn("“\(d.name)” has no preset “\(name)”, so none is on. It has: \(d.presets.map(\.name).joined(separator: ", ")). \(apart(name, from: d, on: clip) ?? "To put the first one on: \(way).")\(fade(name, on: clip))")
            return EffectPreset("Default", [:])
        }
        throw CommandError("“\(d.name)” has no preset “\(name)”. Presets: \(d.presets.map(\.name).joined(separator: ", ")).\(apart(name, from: d, on: clip).map { " " + $0 } ?? "")\(fade(name, on: clip))")
    }

    /// Nobody has changed anything about it since it was added.
    static func isAsItCame(_ e: Effect, _ d: EffectDef) -> Bool {
        e.params.isEmpty || d.presets.contains { p in e.params == p.values.mapValues { Prop($0) }.filter { a, q in d.param(a).map { Prop($0.def) != q } ?? false } }
    }

    /// A fade that is looked for among effects, generators and presets. (Faded colors are something else.)
    private static func fade(_ name: String, on clip: JSON = "<the clip>") -> String {
        guard isFade(name) else { return "" }
        return " To fade the whole video to black at its end: \(Show.call("add_transition", ["transition": "fade to black", "at": "end"])). To let one clip fade out: \(Show.call("apply_motion", ["clip": clip, "motion": "fade out"]))."
    }

    private static func isFade(_ name: String) -> Bool { Op.words(name).contains { w in ["fade", "fades", "fading"].contains(w) || ["fadein", "fadeout", "fadeto"].contains(where: w.hasPrefix) } }

    /// “Strong vignette” is “vignette” with the preset “strong”, where none is given.
    static func parted(_ name: String, _ preset: String?, _ kinds: Set<EffectDef.Kind>, _ call: Call) -> (name: String, preset: String?) {
        if let r = Words.ready(name, kinds) {
            if let preset, Easing.key(preset) != Easing.key(r.preset) { call.warn("“\(r.preset)” in “\(name)” was left out, as “preset” is “\(preset)”.") }
            return (r.def.id, preset ?? r.preset)
        }
        guard let p = Words.portion(name, kinds) else { return (name, preset) }
        if Read.degree(p.how)?.times == 1 { return (p.of, preset) }
        if let preset { call.warn("“\(p.how)” in “\(name)” was left out, as “preset” is “\(preset)”.") }
        return (p.of, preset ?? p.how)
    }

    /// An effect as it was asked for.
    struct Wanted { let name: String; var settings: [String: JSON] = [:], preset: String? }

    /// “black_background”, “whiteBox” and “vhs_and_grain”, written like the ids here: what nothing is called by is meant as words. (A file keeps its name.)
    private static func words(_ n: String) -> String {
        guard n.contains("_") || zip(n, n.dropFirst()).contains(where: { $0.isLowercase && $1.isUppercase }), n.range(of: #"/|\.[a-zA-Z]"#, options: .regularExpression) == nil, base(n) == nil, !isElse(n) else { return n }
        return n.replacingOccurrences(of: #"_+|(?<=\p{Ll})(?=\p{Lu})"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// "glow, vignette", ["glow", "vignette"], [{"type": "glow", "settings": {"amount": 40}}] or {"glow": {"amount": 40}}.
    static func wanted(_ call: Call, _ name: String = "effect") throws -> [Wanted] {
        func fail(_ j: JSON) -> CommandError { CommandError("“\(name)” takes names of effects, or objects like {\"type\": \"glow\", \"settings\": {\"amount\": 40}}, not \(Read.quoted(j)).") }
        func read(_ j: JSON) throws -> [Wanted] {
            guard var o = j.object else { if let n = j.text { return n.allSatisfy(\.isWhitespace) ? [] : [written(n)] }; throw fail(j) }
            guard let key = ["type", "effect", "name", "id", "filter"].compactMap({ w in o.keys.first { Easing.key($0) == w && o[$0]?.text != nil } }).first else {
                // Named by the effect, with its settings or how much of it.
                guard !o.isEmpty else { throw fail(j) }
                return try o.sorted { $0.key < $1.key }.map { k, v in
                    if let s = v.object { return Wanted(name: k, settings: s) }
                    guard Read.number(v) != nil else { throw fail(j) }
                    if case .bool = v { return Wanted(name: k) }
                    return Wanted(name: k, settings: ["amount": v])
                }
            }
            var w = Wanted(name: o.removeValue(forKey: key)?.text ?? "")
            for (k, v) in o {
                if ["settings", "params", "parameters", "values", "options", "props", "properties"].contains(Easing.key(k)), let s = Call.unpacked(v).object { w.settings.merge(s) { a, _ in a } }
                else if Easing.key(k) == "preset" { w.preset = v.text } else { w.settings[k] = v }
            }
            return [w]
        }
        guard let g = call[name] else { return [] }
        let j = Call.unpacked(g), isWritten = j.text?.contains { "(=".contains($0) } ?? false
        let list = try (isWritten ? [written(j.text ?? "")] : j.array?.flatMap(read) ?? (j.object != nil ? read(j) : (j.strings ?? []).map(written))).map { Wanted(name: words($0.name), settings: $0.settings, preset: $0.preset) }
        // “Strong vignette” is a vignette and how much of it, and so is “vignette, strong”. (A new clip with the effect “none” comes without one.)
        return list.filter { !Echo.making.contains(call.op.name) || !Words.noLook($0.name) }.flatMap(apart).map { w in let x = written(w.name); return Wanted(name: x.name, settings: x.settings.merging(w.settings) { a, _ in a }, preset: w.preset ?? x.preset) }.reduce(into: []) { all, w in
            if let i = all.indices.last, all[i].preset == nil, w.settings.isEmpty, Read.degree(w.name) != nil { all[i].preset = w.name; return }
            // (For a song “a little warmth” is the preset of that name, and no color.)
            if Words.preset(w.name, [.audio]) != nil, let on = try? call.finder(call.project()).clips(), on.allSatisfy({ $0.kind == .audio }) { all.append(w); return }
            let p = parted(w.name, w.preset ?? (list.count == 1 && call.op.arg("preset") != nil ? call["preset"]?.text : nil), [.filter, .audio, .generator], call)
            // “A bit warmer” and “more contrast, less color” are values of the tool for colors.
            if Words.known(p.name, [.filter, .audio]) == nil, Words.place(p.name, except: "") == nil, let d = EffectRegistry.shared["colorAdjust"], let v = grade(p.name, d) {
                call.warn("“\(p.name)” was read as \(Read.list(v.sorted { $0.key < $1.key }.map { "\($0.key) \(d.param($0.key)?.describe(.number($0.value)) ?? $0.value.short)" })) of \(d.name).")
                all.append(Wanted(name: d.id, settings: v.mapValues { .number($0) }.merging(w.settings) { $1 }, preset: p.preset))
            } else { all.append(Wanted(name: p.name, settings: w.settings, preset: p.preset)) }
        }
    }

    /// "glow(amount=40, radius=20)" and "eq=contrast=1.2:saturation=1.1": an effect with its settings in one, as scripts and ffmpeg write it.
    static func written(_ s: String) -> Wanted {
        // "blur 20", "glow 50%"
        if let r = s.range(of: #"\s[+-]?\d+(\.\d+)?\s*(%|px)?\s*$"#, options: .regularExpression), s.count < 100, case let name = String(s[..<r.lowerBound]), let d = Words.known(name, [.filter, .audio]), Words.known(s, [.filter, .audio]) == nil, case let about = Words.about(name, d), about?.value == nil, let main = Settings.main(d, about: about?.setting), main.id != "mix",
           // (“Glow 2” is rather the second one.)
           main.unit != .percent || s.hasSuffix("%") || abs(Double(s[r].trimmingCharacters(in: .whitespaces)) ?? 0) >= 5 {
            return Wanted(name: name, settings: [about == nil ? main.id : name: .string(s[r].trimmingCharacters(in: .whitespaces))])
        }
        guard let i = s.firstIndex(where: { "(=".contains($0) }), i > s.startIndex else { return Wanted(name: s) }
        var w = Wanted(name: s[..<i].trimmingCharacters(in: .whitespaces))
        for p in s[s.index(after: i)...].split(whereSeparator: { ",:;()".contains($0) }) {
            let x = p.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            if x.count == 2 { w.settings[x[0]] = .string(x[1]) } else if x.count == 1, w.settings.isEmpty, Read.number(.string(x[0])) != nil { w.settings["amount"] = .string(x[0]) }
            else if x.count == 1, w.preset == nil, Read.degree(x[0]) != nil || Words.known(w.name, [.filter, .audio]).flatMap({ called(x[0], $0) }) != nil { w.preset = x[0] }
        }
        return w
    }

    /// "mask": "none"
    private static func isNoMask(_ s: String) -> Bool { ["", "none", "no", "off", "all", "false"].contains(Easing.key(s)) }

    /// How a stretch of time is called, as the arguments of an adjustment clip.
    static let times = ["start": "at", "starttime": "at", "at": "at", "from": "at", "begin": "at", "time": "at", "attime": "at", "end": "end", "endtime": "end", "until": "end", "to": "end", "duration": "duration", "length": "duration", "seconds": "duration", "dur": "duration"]
    /// The times among what was said beside effects. Some have such a setting themselves, and “duration” is another word for the delay of an echo, but not beside a start.
    private static func when(_ given: [String: JSON], _ defs: [EffectDef], _ k: Clip, _ f: Finder) -> [String: JSON] {
        // (“Beat 8” and “end”. A clip alone can be something to take colors from.)
        func isMoment(_ v: JSON, _ n: String) -> Bool {
            guard let s = v.text?.lowercased(), s.range(of: #"\b(beat|bar|start|end|playhead)\b"#, options: .regularExpression) != nil || f.comp.markers.contains(where: { !$0.name.isEmpty && Easing.key($0.name) == Easing.key(s) }) else { return false }
            return s.range(of: #"^\s*(beat|bar)\s*#?\d+\s*$"#, options: .regularExpression) != nil || (try? f.time(v, n, in: k)) != nil
        }
        let all = given.filter { n, v in times[Easing.key(n)] != nil && (TimeText.read(v, rate: f.comp.rate, length: k.duration) != nil || isMoment(v, n)) }
        return all.contains { n, _ in defs.allSatisfy { Settings.named(n, nil, $0) == nil } } ? all.filter { n, _ in defs.allSatisfy { Finder.pick(n, $0.allParams) == nil } } : [:]
    }
    /// From when to when it is to be there, by what was said beside it: in seconds from the start of that clip.
    static func stretch(_ own: [String: JSON], of k: Clip, _ f: Finder, _ call: Call) throws -> (from: Double, to: Double) {
        func given(_ w: String) -> (name: String, value: JSON)? { own.sorted { $0.key < $1.key }.first { times[Easing.key($0.key)] == w }.map { ($0.key, $0.value) } }
        let at = given("at"), end = given("end").map { (name: "end", value: $0.value) }, long = try given("duration").map { try f.time($0.value, $0.name, in: k) }
        let t = try Motion.times([at, end].compactMap { $0 }, k, f, note: call.warn), last = end == nil ? nil : t.last
        // An end and a length say when it starts, too.
        let from = at != nil ? t[0] : long.flatMap { l in last.map { max(0, $0 - l) } } ?? 0, to = (at != nil || last == nil ? long.map { from + $0 } : nil) ?? last ?? k.duration
        if from < f.comp.frame, to < f.comp.frame { return (0, k.duration) }
        guard to > from + 1e-6 else { throw CommandError("It has to end after it starts: \(Show.seconds(from)) to \(Show.seconds(to)) doesn't.") }
        return (from, to)
    }

    /// "start": 1, "duration": 2 with an effect: it lasts as long as its clip, so for a part of it an adjustment clip with the effect lies over that part.
    /// - Parameter look: What that clip gets instead of an effect.
    private static func part(_ list: inout [Wanted], _ settings: inout [String: JSON], _ preset: String?, look: [String: JSON]? = nil, inside: Bool, _ call: Call) throws -> Detour? {
        // (Among its settings they are meant the same way.)
        let given = call.rest.merging(settings.merging(list.count == 1 ? list[0].settings : [:]) { a, _ in a }) { a, _ in a }
        guard given.keys.contains(where: { times[Easing.key($0)] != nil }), case let f = try call.finder(try call.project()), case let on = try f.editable(), let first = on.first(where: \.kind.isVisual) ?? on.first else { return nil }
        let defs = list.compactMap { w in (first.kind.isVisual ? Words.known(w.name, [.filter]) : nil) ?? (Words.look(w.name) == nil ? try? def(w.name, [.filter, .audio], "effect", over: first) : EffectRegistry.shared[ChimeraFX.effect]) }
        let isSound = defs.contains { $0.kind == .audio }, fit = on.filter { isSound ? $0.kind.hasAudio : $0.kind.isVisual }
        guard defs.count == list.count, let k = fit.first else { return nil }
        let own = when(given, defs, k, f), isDeep = own.keys.contains { call.rest[$0] == nil }
        guard !own.isEmpty else { return nil }
        for n in own.keys { settings[n] = nil; if list.count == 1 { list[0].settings[n] = nil } }
        let what = look == nil ? "effect" : "look", e = f.comp.frame, rest = settings.merging(call.rest.filter { own[$0.key] == nil }) { a, _ in a }
        // (Several clips have only the time of the video in common.)
        var whole = k
        if on.count > 1 { (whole.start, whole.duration) = (0, f.comp.duration) }
        let (from, to) = try stretch(own, of: whole, f, call), start = whole.start + from, stop = whole.start + min(whole.duration, to)
        let fx = listed(list, rest, preset), names = fx.map { $0.object?.count == 1 ? $0["type"] ?? $0 : $0 }, one: JSON = names.count == 1 ? names[0] : .array(names), video = meanwhile(look ?? ["effect": one], own, f)
        // The same call without the times that it had.
        let bare: [String: JSON] = isDeep ? ["effect": one, "settings": .null, "preset": .null] : rest.isEmpty ? [:] : ["settings": .object(rest)]
        if from > whole.duration - e / 2 {
            if on.count > 1 { throw CommandError("The video is over by then: it is \(Show.seconds(f.comp.duration)) long.") }
            let l = min(k.duration, to - from), last = isSound || inside || l < e ? "" : " For its last \(Show.seconds(l)): \(call.again(["start": .number((k.duration - l).tidy), "end": .number(k.duration.tidy)].merging(bare) { $1 }))."
            throw CommandError("\(k.label) is over by then: it is \(Show.seconds(k.duration)) long, and “start” and “end” are seconds from its start.\(last)\(isSound || inside || from > f.comp.duration - e ? "" : " For that time of the video, whatever is there: \(video).")")
        }
        if let a = fit.map(\.start).min(), let b = fit.map(\.end).max(), start < a + e, stop > b - e {
            _ = call.takeRest { own.keys.contains($0) }
            call.warn("\(ends(own) == nil ? "" : "“from” and “to” were read as times. ")\(on.count == 1 ? "\(k.id) is \(Show.seconds(k.duration)) long, so all of it has the \(what)." : "All of these clips are within that time, so each has the \(what) from its start to its end.")")
            return nil
        }
        // An adjustment clip has no sound, and none of the masks of this one.
        if isSound || inside {
            func cuts(_ k: Clip) -> [Double] { [start, stop].filter { $0 > k.start + e && $0 < k.end - e } }
            func ids(_ l: [Clip]) -> JSON { .string(l.map(\.id).joined(separator: ", ")) }
            let there = fit.filter { $0.start < stop - e && $0.end > start + e }, cut = there.filter { !cuts($0).isEmpty }, at = Set(cut.flatMap(cuts)).sorted().map(\.tidy.short).joined(separator: ", ")
            guard !there.isEmpty else { throw CommandError("None of these clips is there at \(Show.span(start, stop)).") }
            let whose = "\(isSound ? "A sound effect" : look == nil ? "An effect in a mask" : "A look in a mask") lasts as long as its clip."
            if cut.isEmpty { throw CommandError("\(whose) At that time there \(there.count == 1 ? "is" : "are") only \(Finder.some(there)): \(call.again(["clip": ids(there)].merging(bare) { $1 })).") }
            throw CommandError("\(whose) For a part of \(on.count == 1 ? k.id : "these clips") make a clip of that first: \(Show.call("split", .object(["clip": ids(cut), "at": .string(at)].merging(home(f)) { $1 }))). Then put it on \(there.count == 1 ? "that one" : "those").")
        }
        if on.count > 1 { throw CommandError("\(look == nil ? "An effect" : "A look") lasts as long as its clip. For a part of the video: \(video).") }
        _ = call.takeRest { own.keys.contains($0) }
        // Right over the clip, so that titles above it stay as they are. (Around words and small pictures the others show.)
        let isAll = Check.hides(k, at: (start + stop) / 2, f.project, f.comp)
        let under = isAll ? nil : f.comp.clips.first { $0.lane < k.lane && $0.start < stop && $0.end > start && $0.enabled && $0.kind.isVisual && $0.kind != .adjustment }
        return over(list, settings, preset, start, stop, above: k.lane < 0 ? nil : k.id, f, call, "An effect lasts as long as its clip. For \(Show.span(start, stop)) it is an adjustment clip over \(k.id).\(under == nil ? "" : " It changes everything that is below it, not only \(k.id).")")
    }
    /// The same for what commands put on: effects, looks, values of a look and stacks.
    static func part(_ ops: [[String: JSON]], _ call: Call) throws -> Detour? {
        var list: [Wanted] = [], none: [String: JSON] = [:], values: [String: JSON] = [:]
        for o in ops {
            if let s = o["stack"]?.text.flatMap({ PresetRegistry.shared.stack($0) }) { list += s.effects.filter { EffectRegistry.shared[$0.type] != nil }.map { Wanted(name: $0.type, settings: $0.params.mapValues(\.json)) } }
            else if let n = (o["effect"] ?? o["look"])?.text { list.append(Wanted(name: n, settings: o["settings"]?.object ?? o["strength"].map { ["strength": $0] } ?? [:], preset: o["preset"]?.text)) }
            else if [nil, "apply_look"].contains(o["op"]?.text) { values.merge(o.filter { $0.key != "op" }) { $1 } }
        }
        if values.isEmpty { return list.isEmpty ? nil : try part(&list, &none, nil, inside: false, call) }
        let fx = listed(list, [:], nil).map { $0.object?.count == 1 ? $0["type"] ?? $0 : $0 }, look: [String: JSON] = ["look": .object(values)]
        list.append(Wanted(name: ChimeraFX.effect))
        return try part(&list, &none, nil, look: fx.isEmpty ? look : look.merging(["effect": .array(fx)]) { $1 }, inside: false, call)
    }
    /// The same for a time of the video, as a call.
    private static func meanwhile(_ what: [String: JSON], _ when: [String: JSON], _ f: Finder) -> String {
        Show.call("add_adjustment", .object(when.sorted { $0.key < $1.key }.reduce(into: what.merging(home(f)) { $1 }) { $0[times[Easing.key($1.key)] ?? $1.key] = $1.value }))
    }
    /// The composition these clips are in, when it isn't the main one.
    private static func home(_ f: Finder) -> [String: JSON] { f.comp.id == f.project.main ? [:] : ["comp": .string(f.comp.id)] }

    /// {"from": 0, "to": 20}, when both are numbers.
    private static func ends(_ given: [String: JSON]) -> (from: (value: Double, unit: String), to: (value: Double, unit: String))? {
        guard let a = given["from"].flatMap(Read.number), let b = given["to"].flatMap(Read.number) else { return nil }
        return ((a.value, a.unit), (b.value, b.unit))
    }
    /// Beside an effect they are times, unless they can't be: then its value goes from one to the other.
    static func reach(_ call: Call) throws -> [String: JSON] {
        guard let x = ends(call.rest), case let f = try call.finder(try call.project()), case let on = try f.editable() else { return [:] }
        let isTime = [x.from.unit, x.to.unit].allSatisfy { ["", "s", "sec", "secs", "second", "seconds"].contains($0) } && x.to.value >= x.from.value && x.to.value <= max(f.comp.duration, on.map(\.end).max() ?? 0) + f.comp.frame
        return isTime && !call.rest.keys.contains { !["from", "to"].contains($0) && times[Easing.key($0)] != nil } ? [:] : call.rest.filter { ["from", "to"].contains($0.key) }
    }

    /// Effects as add_adjustment takes them, each with the settings that are for it.
    private static func listed(_ list: [Wanted], _ settings: [String: JSON], _ preset: String?) -> [JSON] {
        list.map { w in
            let set = w.settings.merging(settings.filter { n, _ in list.count == 1 || isFor(n, w.name, of: list.map(\.name)) }) { a, _ in a }
            var one: [String: JSON] = ["type": .string(w.name)]
            if !set.isEmpty { one["settings"] = .object(set) }
            if let n = w.preset ?? preset { one["preset"] = .string(n) }
            return .object(one)
        }
    }

    /// Bars and the display of a camera belong to the whole picture: on every clip they would move along with it, and cut off its texts.
    private static func whole(_ list: [Wanted], _ settings: [String: JSON], _ preset: String?, _ call: Call) throws -> Detour? {
        guard list.count == 1, let d = Words.known(list[0].name, [.filter]), ["cinemaBars", "viewfinder"].contains(d.id), !call.has("mask"), case let f = try call.finder(try call.project()), case let on = try f.editable().filter(\.kind.isVisual), on.count > 1 else { return nil }
        let a = on.map(\.start).min() ?? 0, b = on.map(\.end).max() ?? 0
        return over(list, settings, preset, a, b, above: nil, f, call, "“\(d.name)” belongs to the whole picture, so it lies over these \(on.count) clips once, as an adjustment clip.")
    }

    /// The same effects as an adjustment clip over a stretch of the timeline.
    private static func over(_ list: [Wanted], _ settings: [String: JSON], _ preset: String?, _ a: Double, _ b: Double, above: ID?, _ f: Finder, _ call: Call, _ note: String) -> Detour? {
        let fx = listed(list, settings.merging(call.rest) { a, _ in a }, preset)
        for n in call.rest.keys { _ = call.takeRest { $0 == n } }
        for n in ["settings", "preset", "effect", "except"] { call.forget(n) }
        var more: [String: JSON] = ["effect": fx.count == 1 ? fx[0] : .array(fx), "at": .number(a.tidy), "duration": .number((b - a).tidy)].merging(home(f)) { $1 }
        if let above { more["lane"] = .string("above \(above)") }
        return call.handed(to: "add_adjustment", without: "clip", more, note)
    }

    /// "all" are the clips themselves: through an adjustment clip over them the same effect would show a second time.
    private static func once(_ clips: [Clip], _ call: Call) -> [Clip] {
        let under = clips.filter { $0.kind != .adjustment }
        return isAll(call) && under.contains(where: \.kind.isVisual) ? under : clips
    }
    /// The clips in it, each of them once.
    private static func each(_ had: [(clip: Clip, effect: ID)]) -> [Clip] { had.map(\.clip).reduce(into: []) { l, k in if !l.contains(where: { $0.id == k.id }) { l.append(k) } } }
    static func isAll(_ call: Call) -> Bool { isAll(call["clip"]) }
    static func isAll(_ j: JSON?) -> Bool { ["all", "everything", "allclips", "every"].contains(Easing.key(j?.text ?? "")) }

    /// Frames, windows and displays are drawn around a whole picture. Around a word they are too small to be made out.
    private static func isFrame(_ d: EffectDef) -> Bool { d.category == .frame && !["dropShadow", "outline", "longShadow", "floorReflection"].contains(d.id) || ["cyberHud", "mediaPlayer", "desktopWindow", "downloadedVideo"].contains(d.id) }
    /// A text or a shape beside whole pictures, which goes without them.
    static func isSmall(_ k: Clip, for d: EffectDef?, beside clips: [Clip]) -> Bool { [.text, .shape].contains(k.kind) && d.map(isFrame) == true && clips.contains { $0.kind.isVisual && ![.text, .shape, .null].contains($0.kind) } }

    /// Adds an effect to a clip. Says what was set.
    @discardableResult
    static func add(_ name: String, _ settings: [String: JSON], preset wanted: String?, mask: ID? = nil, called: String? = nil, kinds: Set<EffectDef.Kind> = [.filter, .audio], like: Clip? = nil, once: Bool = false, second: Bool = false, to id: ID, _ comp: ID, _ call: Call, in p: inout Project) throws -> (id: ID, text: String, set: [String]) {
        guard let c = p.comp(comp), let k = c.clip(id) else { return ("", "", []) }
        let d = try def(name, kinds, "effect", over: like ?? k, note: call.warn)
        if d.kind == .audio { guard k.kind.hasAudio else { throw CommandError("“\(d.name)” is a sound effect, and \(k.label) is \(k.article) clip without sound.") } }
        else { guard k.kind.isVisual else { throw CommandError("“\(d.name)” changes pictures, and \(k.label) is \(k.kind == .audio ? "sound" : "an empty clip").\(k.kind == .audio ? " Sound effects: \(Show.call("list_effects", ["kind": "sounds"]))." : "")") } }
        // (On anything else it would be there and do nothing.)
        if d.stage == .shaky, k.kind != .video { throw CommandError("“\(d.name)” takes the shake out of footage, and \(k.label) is \(k.article) clip.\(k.kind == .comp ? " Put it on the videos in it." : k.kind == .adjustment ? " Put it on the videos below." : "")") }
        var settings = settings, wanted = wanted
        if d.id == ChimeraFX.effect, settings["look"] == nil {
            guard let w = wanted, Words.anyLook(w) != nil else { throw CommandError("\(wanted.map { "There is no look “\($0)”. " } ?? "")“ChimeraFX” is the tool that puts looks on. \(looks(like: wanted, for: .string(id)))") }
            // (It has presets of some of them only.)
            (settings["look"], wanted) = (.string(try look(named: .string(w), note: call.warn).json), nil)
        }
        if d.id == ChimeraFX.effect, let w = wanted, isShare(w) { (settings["strength"], wanted) = (settings["strength"] ?? .string(w), nil) }
        var e = Effect(id: p.newID("e"), type: d.id, mask: mask)
        e.name = called.flatMap { ownName($0, d) }
        if let wanted { settings["preset"] = .string(wanted) }
        let f = Finder(project: p, comp: c, open: call.open, call: call)
        var said = try fill(&e, d, settings, f.scene(k), name: name, on: id, second: second || k.effects.contains { $0.type == d.id }, call)
        if d.id == "border", mask == nil, e.params["radius"] == nil, !said.contains(where: { $0.id == "radius" }), let r = round(e, k), r > 0, let s = d.param("radius") { e.params["radius"] = Prop(.number(r)); said.append(("radius", "radius \(Show.value(.number(r), s))")) }
        // (By chance it does something or not, about three times a second: in a short clip that can be never.)
        let isRare = k.duration < 1.01 && !said.contains { $0.id == "often" } && d.param("often").map { $0.kind == .number && (e.params["often"]?.value ?? $0.def).number < 100 } ?? false
        if isRare { e.params["often"] = Prop(.number(100)); said.append(("often", "often 100%")) }
        // (Controls do nothing by themselves: they hold values for expressions, and several of them are usual.)
        if once, d.id != "controls", let o = k.effects.first(where: { $0.type == e.type && $0.enabled && $0.mask == e.mask && $0.params == e.params && (e.name == nil || $0.name == e.name) }) {
            call.hush(to: call.warnings.map { $0.replacingOccurrences(of: "\"effect\": \"\(e.id)\"", with: "\"effect\": \"\(o.id)\"") })
            return (o.id, "", [])
        }
        if isRare { call.warn("\(d.name) comes and goes by chance, and in so short a time it may never come. So “often” was set to 100%.") }
        if d.stage == .shaky, let o = k.effects.first(where: { $0.type == e.type && $0.enabled }), case let new = o.params.merging(e.params, uniquingKeysWith: { $1 }) {
            if new == o.params { return (o.id, "", []) }
            Edits.change(id, comp, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == o.id }) { x.effects[i].params = new } }
            call.warn("\(k.label) had \(Show.named(o, k)) already, so that one has these settings now. A second one would do nothing.")
            return (o.id, "\(Show.named(o, k)) with \(said.map(\.text).joined(separator: ", "))", said.map(\.id))
        }
        Edits.change(id, comp, in: &p) { $0.effects.append(e); $0.keepNames(of: k) }
        for b in join(k, comp, in: &p) { call.warn("\(b.name) runs along the round corners now: \(b.change).") }
        let now = p.comp(comp)?.clip(id) ?? k
        isTaken(e.name, e.id, now, call)
        if e.name == nil, let first = k.effects.first(where: { $0.type == d.id }) { call.warn("\(id) already had \(d.name); this is a second one, called “\(now.called(e))”. The first is changed by set_effect with \"effect\": \"\(first.id)\".") }
        if idle.contains(d.id), e.params.keys.allSatisfy({ $0 == "mix" }) {
            let some = Words.about(name, d).flatMap { d.param($0.setting) }.map { ", like {\"\($0.id)\": \(seen($0).short)}" } ?? ""
            let note = "\(d.name) changes nothing until something is set\(some): with set_effect\(d.presets.isEmpty ? "" : ", or a preset")."
            call.warn(note)
            call.draft?.idle.append((e.id, note))
        }
        if e.type == "colorMatch", isIdle(e) {
            let way = model(for: k, p, c).map { ", like \($0.label): \(Show.call("set_effect", ["clip": .string(id), "effect": .string(e.id), "settings": ["from": .string($0.id)]]))." }
            call.warn("\(d.name) changes nothing until it has a picture whose colors it takes\(way ?? ", and the project has no other one. Bring one in with import_media, then give its id as “from”.")")
        }
        if hasNoRoom(e, on: k, p, c) { call.warn("\(k.id) fills the frame, so there is no room for \(d.name) around it. It shows on a smaller picture (set “scale”), a text, or somebody cut out (add_effect “cutout”).") }
        // Somebody relies on it, so what it can't do is said.
        if d.id == "hideFaces" { call.warn("A face that is half hidden, turned away or far off can be missed. Look at some frames before it goes out; “censor” covers what is left.") }
        let ready = said.first { $0.id == "preset" }?.text, own = said.filter { $0.id != "preset" }.map(\.text)
        return (e.id, "\(ready.map { "\(now.called(e)) \($0) (\(e.id))" } ?? Show.named(e, now))\(own.isEmpty ? "" : " with \(own.joined(separator: ", "))")", said.map(\.id))
    }

    /// How round a Border has to be to run along the Rounded Corners of its clip. Nothing where they move.
    private static func round(_ line: Effect, _ k: Clip) -> Double? {
        guard let r = k.effects.first(where: isRound), r.params["corners"].map({ $0.value.text == "all" }) ?? true else { return 0 }
        guard ["radius", "size"].allSatisfy({ r.params[$0]?.isAnimated != true }), line.params["inset"]?.isAnimated != true else { return nil }
        // (Under them it gets smaller with the picture.)
        let inset = number("inset", line), all = number("radius", r) / (inset >= 0 ? max(number("size", r), 1) / 100 : 1) - inset
        return ((all * 10).rounded() / 10).clamped(0, 2000)
    }
    private static func isRound(_ e: Effect) -> Bool { e.type == "roundCorners" && e.enabled && e.mask == nil }
    private static func number(_ n: String, _ e: Effect) -> Double { (e.params[n]?.value ?? EffectRegistry.shared[e.type]?.param(n)?.def)?.number ?? 0 }

    /// A Border over Rounded Corners fills them up again, and a square one under them loses its corners. So a new one of the two goes where it belongs, and the border keeps
    /// to the corners when those change or go. (One with a radius of its own stays as it is.)
    static func join(_ was: Clip, _ comp: ID, in p: inout Project) -> [(name: String, change: String)] {
        guard var k = p.comp(comp)?.clip(was.id), k.effects != was.effects, let s = EffectRegistry.shared["border"]?.param("radius") else { return [] }
        var said: [(name: String, change: String)] = []
        func old(_ id: ID) -> Effect? { was.effects.first { $0.id == id } }
        for e in k.effects where e.type == "border" && e.mask == nil {
            // (What it draws outside of the picture would be cut off by the corners.)
            if let r = k.effects.first(where: isRound), old(e.id) == nil || old(r.id) == nil, case let isUnder = number("inset", e) >= 0, case let new = old(e.id) == nil ? e : r, case let other = new.id == e.id ? r : e,
               let i = k.effects.firstIndex(where: { $0.id == new.id }), case let one = k.effects.remove(at: i), let to = k.effects.firstIndex(where: { $0.id == other.id }) { k.effects.insert(one, at: (new.id == e.id) == isUnder ? to : to + 1) }
            guard let o = old(e.id), o.params["radius"] == e.params["radius"], e.params["radius"]?.isAnimated != true, round(o, was) == number("radius", o), let r = round(e, k), r != number("radius", e), let i = k.effects.firstIndex(where: { $0.id == e.id }) else { continue }
            k.effects[i].params["radius"] = r == 0 ? nil : Prop(.number(r))
            said.append((k.called(e), "radius \(Show.value(.number(number("radius", e)), s)) → \(Show.value(.number(r), s))"))
        }
        Edits.change(was.id, comp, in: &p) { $0.effects = k.effects }
        return said
    }

    /// Another effect of the clip has the name already that this one was to have: then it isn't called what was asked for.
    private static func isTaken(_ name: String?, _ id: ID, _ k: Clip, _ call: Call) {
        guard let name, let now = k.effectNames[id], now != name else { return }
        call.warn("Another effect on \(k.id) is called “\(name)”, so this one is “\(now)”.")
    }

    /// A name for an effect. What it is called anyway isn't one.
    private static func ownName(_ s: String, _ d: EffectDef) -> String? {
        let s = s.trimmingCharacters(in: .whitespacesAndNewlines), k = Easing.key(s)
        return s.isEmpty || k == Easing.key(d.name) || k == Easing.key(d.id) ? nil : String(s.prefix(200))
    }

    /// “Low” beside “contrast” is about the contrast, and no preset of the tool. (Where it `is` there so is “none”: what else is set in it stays.)
    private static func aim(_ word: inout String?, _ settings: inout [String: JSON], at about: String?, _ d: EffectDef, is there: Bool) {
        guard let w = word, idle.contains(d.id), called(w, d) == nil, let s = about.flatMap(d.param), case let none = plain.contains(Easing.key(w)), none ? there : Read.isAmount(w, s), !settings.contains(where: { Settings.named($0.key, $0.value, d, about: s.id)?.id == s.id }) else { return }
        (settings[s.id], word) = (none ? s.def.json : .string(w), nil)
    }

    /// Forty of "cool" is forty to the cool side, and so is a lot or more of it. (Where it `is` there the setting's own name with a number is that number.)
    private static func turn(_ settings: inout [String: JSON], _ about: (setting: String, value: String?)?, _ d: EffectDef, is there: Bool) {
        guard about?.value?.hasPrefix("-") ?? false, let s = about.flatMap({ d.param($0.setting) }) else { return }
        for (k, v) in settings {
            guard let n = v.text, Settings.named(k, v, d, about: s.id)?.id == s.id else { continue }
            if let x = Read.number(v)?.value { if x > 0, !there || Finder.pick(k, d.allParams) == nil { settings[k] = .string("-" + n) } } else if let by = Read.step(n, s) { settings[k] = .string("\(by < 0 ? "+" : "-")=\(abs(by).short)") }
            else if Read.degree(n) != nil, let x = (try? Read.value(v, s, old: s.def, Read.Scene(frame: .zero), note: { _ in }))?.number, x > 0 { settings[k] = .number(-x) }
        }
    }

    /// Sets settings of an effect or transition that isn't in the project yet: first what its name says about them, then what was asked for.
    /// - Parameter second: One of these clips has such an effect already, so advice names this one by its id.
    static func fill(_ e: inout Effect, _ d: EffectDef, _ settings: [String: JSON], _ scene: Read.Scene, name: String, on id: ID? = nil, second: Bool = false, _ call: Call) throws -> [(id: String, text: String)] {
        let clip = (second ? nil : call["clip"]) ?? id.map { .string($0) } ?? "<the clip>"
        var said: [(id: String, text: String)] = [], settings = settings, implied = Words.more(name, d)
        func take(_ key: String) -> JSON? { settings.keys.first { Easing.key($0) == key }.flatMap { settings.removeValue(forKey: $0) } }
        let ready = implied.removeValue(forKey: "preset")
        var word = (take("preset") ?? ready)?.text
        let about = Words.about(name, d)
        aim(&word, &settings, at: about?.setting, d, is: false)
        if let w = word, let m = meant(w, d, settings.merging(implied) { a, _ in a }, on: clip, call) {
            if !m.said.isEmpty { call.warn(m.said) }
            word = m.preset
            settings.merge(m.settings) { a, _ in a }
        }
        let wanted = try word.map { try preset($0, d, new: true, on: clip, as: second ? e.id : nil, call) }
        // (How it comes anyway is no choice: who writes "default" hears which ones there are.)
        if let p = wanted, !p.values.isEmpty || p.name != "Default" { e.params = p.values.mapValues { Prop($0) }; said.append(("preset", "“\(p.name)”")) }
        for k in ["enabled", "on"] where d.param(k) == nil { if let b = take(k)?.bool { e.enabled = b } }
        turn(&settings, about, d, is: false)
        let given = Settings.read(settings, d, about: about?.setting, note: call.warn)
        func put(_ s: ParamSpec, _ v: Value, _ way: String? = nil) {
            e.params[s.id] = Prop(v)
            said.removeAll { $0.id == s.id }
            said.append((s.id, "\(s.id) \(Show.value(v, s))\(way.map { " = \($0)" } ?? "")"))
        }
        for f in Settings.read(implied, d, note: { _ in }) + given {
            // (“More” beside a preset is more than that has.)
            var new = try Read.value(f.value, f.spec, old: e.params[f.spec.id]?.value ?? f.spec.def, name: "\(d.id).\(f.spec.id)", scene, note: call.warn)
            // Alone it isn't a list of all settings with one that stays as it is.
            if f.spec.id == "saturation", given.count == 1, new.number == 0, f.spec.def.number == 0, let least = f.spec.range?.lowerBound, least < 0 {
                new = .number(least)
                call.warn("“saturation” counts from 0, where nothing changes: 0 was read as no color at all, \(least.short)%.")
            }
            put(f.spec, new, f.said)
        }
        if wanted == nil, let n = Settings.counted(said.map(\.id), d) { put(n.spec, n.value) }
        if wanted == nil, isPlain(d, said.map(\.id)), let s = d.param("style") { put(s, .text("solid")) }
        for x in Settings.wake(&e.params, for: said.map(\.id), d, note: call.warn) { put(x.spec, x.value) }
        e.params = e.params.filter { k, q in d.param(k).map { Prop($0.def) != q } ?? false }
        return said
    }

    /// A border runs from its color to a second one. Who names one color wants a border in that.
    private static func isPlain(_ d: EffectDef, _ set: [String]) -> Bool { d.id == "border" && set.contains("color") && !set.contains { ["style", "second", "speed", "dash"].contains($0) } }

    /// Nothing of an effect can be seen: it draws around the picture, and this one fills the frame.
    public static func hasNoRoom(_ e: Effect, on k: Clip, _ p: Project, _ c: Comp) -> Bool {
        guard around.contains(e.type), e.params["place"].map({ $0.value.text == "outside" }) ?? true else { return false }
        var before = k
        before.effects = Array(k.effects.prefix { $0.id != e.id })
        return bare(before, p, c)
    }

    /// A picture that fills the frame and has no edges in it either.
    private static func bare(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        guard [.video, .image, .solid].contains(k.kind), k.masks.isEmpty, k.matte == nil, !k.effects.contains(where: { [.key, .frame].contains(EffectRegistry.shared[$0.type]?.category) }), let b = Sizing.box(k, p, c, at: k.start + k.duration / 2) else { return false }
        return b.min.x < 2 - c.size.x / 2 && b.min.y < 2 - c.size.y / 2 && b.max.x > c.size.x / 2 - 2 && b.max.y > c.size.y / 2 - 2
    }

    /// “None” is no effect, and what is on these clips doesn't go by a guess.
    private static func notNone(_ names: [String], _ call: Call) throws {
        guard let n = names.first(where: { Words.noLook($0) && Words.known($0, nil) == nil }) else { return }
        // (What a generator shows is an effect, too, and stays.)
        func own(_ k: Clip) -> [Effect] { k.effects.filter { EffectRegistry.shared[$0.type]?.kind != .generator } }
        let clips = try call.finder(call.project()).editable(), on = clips.filter { !own($0).isEmpty }, isAll = on.allSatisfy { own($0).count == $0.effects.count }
        guard clips.allSatisfy({ Finder.effect(n, $0) == nil }) else { return }
        if on.isEmpty { throw CommandError("“\(n)” is no effect, and \(clips.count == 1 ? "\(clips[0].label) has none" : "none of these clips has one") to take off.") }
        let one = on.count == 1 ? on[0] : nil, there = one.map { k in "\(k.label) has \(Read.list(own(k).map { Show.effect($0, k) })). To take \(own(k).count == 1 ? "that" : "them") off" } ?? "To take all effects off \(Finder.some(on))"
        throw CommandError("“\(n)” is no effect. \(there): \(Show.call("remove_effect", ["clip": .string(on.map(\.id).joined(separator: ", ")), "effect": .string(isAll ? "all" : on.flatMap(own).map(\.id).joined(separator: ", "))])).")
    }

    static func add(_ call: Call) throws -> CommandResult {
        if let m = try call.text("mask"), isNoMask(m) { call.forget("mask") }
        var list = try wanted(call), kinds: Set<EffectDef.Kind> = [.filter, .audio]
        let preset = try call.text("preset")
        guard !list.isEmpty else { throw CommandError("Say which effect; list_effects finds one.") }
        try notNone(list.map(\.name), call)
        var settings = try call.settings()
        // "vhs.mix" is for the VHS alone.
        if case let own = list.map({ Words.known($0.name, kinds) }), case let sorted = heads(settings.merging(call.rest) { a, _ in a }, own: own.compactMap { $0 }), let odd = sorted.keys.sorted().first(where: { !$0.isEmpty }) {
            var left = sorted
            settings = left.removeValue(forKey: "") ?? [:]
            _ = call.takeRest()
            for (h, s) in sorted where !h.isEmpty { if let i = list.indices.first(where: { Easing.key(list[$0].name) == Easing.key(h) || own[$0] != nil && own[$0]?.id == Words.known(h, kinds)?.id }) {
                if list.count == 1, case let (all, twice) = merged(["": settings.filter { s[$0.key] != nil }, h: s]) { list[i].settings.merge(all) { a, _ in a }; if !twice.isEmpty { call.warn(String(twice.dropFirst())) } } else { list[i].settings.merge(s) { a, _ in a } }
                left[h] = nil
            } }
            if let (h, s) = left.first, case let n = list[0].name, case let k = try call.finder(call.project()).editable().first(where: { Finder.effect(h, $0) != nil }) {
                let mine = settings.merging(s.filter { own[0]?.param($0.key) != nil }) { a, _ in a }
                let its = k.map { Show.call("set_effect", ["project": .str(call.found), "clip": .string($0.id), "effect": .str(Finder.effect(h, $0)?.id), "settings": .object(s)]) } ?? call.again(["effect": .string(h), "settings": .object(s)])
                // (“Speed” alone doesn't say how fast.)
                let isOpen = mine.isEmpty && (said[Easing.key(n)] != nil || properties[Easing.key(n)].map { $0 != true } ?? false)
                throw CommandError("“\(odd)” is an effect of its own, and “effect” says \(Read.quoted(call["effect"] ?? .null)). For \(h): \(its).\(own[0] == nil && (isOpen || !isElse(n)) ? "" : " For \(n): \(call.again(["effect": .string(n), "settings": mine.isEmpty ? .null : .object(mine)])).")")
            }
        }
        // "e4" is one that is on a clip already.
        if let w = list.first?.name, w.range(of: #"^[eE]\d+$"#, options: .regularExpression) != nil, let p = try? call.project(), let (k, e) = p.comps.flatMap(\.clips).lazy.compactMap({ k in k.effects.first { $0.id == w.lowercased() }.map { (k, $0) } }).first {
            throw CommandError("\(e.id) is the \(EffectRegistry.shared[e.type]?.name ?? e.type) that \(k.label) has already. To change it: \(Show.call("set_effect", ["project": .string(p.id), "clip": .string(k.id), "effect": .string(e.id), "settings": Settings.other(e)])). To give it to other clips as well use its name, \"\(e.type)\".")
        }
        if list.count == 1 {
            // “Dream diary 50%”, “cinematic 50%”: how much of a stack, of a look or of an effect.
            if !call.has("mask"), Words.known(list[0].name, kinds) == nil, Words.ready(list[0].name, kinds) == nil, let p = dosed(list[0].name), p.strength.contains("%") {
                if Words.known(p.look, kinds) != nil { list[0] = Wanted(name: p.look, settings: ["amount": .string(p.strength)].merging(list[0].settings) { $1 }, preset: list[0].preset) } else if let x = stack(p, "effect", call) { throw x } else if let l = Words.look(p.look),
                    let x = call.handed(to: "apply_look", without: "effect", ["look": .string(l.name), "strength": .string(p.strength)], "“\(l.name)” is a look, so apply_look was used.") { throw x }
                // “Opacity 50%” and “volume 50%” are what every clip has.
                if Words.known(p.look, kinds) == nil, ["opacity", "volume", "scale", "size", "zoom", "speed"].contains(Easing.key(p.look)), let x = call.handed(to: "set", without: "effect", ["set": [["size": "scale", "zoom": "scale"][Easing.key(p.look)] ?? Easing.key(p.look): .string(p.strength)]], "“\(p.look)” is a property of the clip itself, so set was used.") { throw x }
            }
            if Words.known(list[0].name, kinds) == nil, let d = try Track.meant(by: "effect", list[0].name, call) ?? brought(list[0].name, list[0].settings.merging(settings.merging(call.rest) { a, _ in a }) { a, _ in a }, call) { throw d }
            // {"effect": "generator", "settings": {"kind": "audio bars"}}: the name is among the settings.
            if Words.known(list[0].name, kinds) == nil, Words.place(list[0].name, except: "") == nil, let hit = settings.first(where: { k, v in ["kind", "type", "name", "effect", "generator", "preset"].contains(Easing.key(k)) && v.text.map { Words.known($0, [.filter, .audio, .generator]) != nil } ?? false }) {
                settings[hit.key] = nil
                list[0] = Wanted(name: hit.value.text ?? "", settings: list[0].settings, preset: list[0].preset)
            }
            // Limited to a mask it is one effect more, beside the look that the clip may have.
            if call.has("mask"), Words.known(list[0].name, kinds) == nil, case let part = dosed(list[0].name), let l = behind(list[0].name) ?? Words.look(part?.look ?? list[0].name)?.name {
                let how = part?.strength ?? (l.isEmpty ? nil : (list[0].preset ?? preset).flatMap { isShare($0) ? $0 : nil })
                list[0] = Wanted(name: ChimeraFX.effect, settings: list[0].settings.merging(how.map { ["strength": .string($0)] } ?? [:]) { a, _ in a }, preset: l.isEmpty ? list[0].preset : l)
            }
            // Looks have a command of their own, which knows them by all their names. Here "cinematic" was none, and the tool lay on the clip without a look.
            if Easing.key(list[0].name).hasPrefix("chimerafx"), !call.has("mask"), let op = Op.find("apply_look") {
                var s = list[0].settings.merging(settings.merging(call.rest) { a, _ in a }) { a, _ in a }
                func take(_ n: String) -> JSON? { s.keys.first { Easing.key($0) == n }.flatMap { s.removeValue(forKey: $0) } }
                let own = take("look"), ready = take("preset") ?? (list[0].preset ?? preset).map { .string($0) }, name = behind(list[0].name) ?? ""
                if !name.isEmpty || own != nil, let w = ready?.text, isShare(w), !s.keys.contains(where: { Easing.key($0) == "strength" }) { s["strength"] = ready }
                let look = !name.isEmpty ? .string(name) : own ?? ready ?? (s.keys.contains { n in amounts.contains { Easing.key($0) == Easing.key(n) } } ? nil : .string("chimeraFX"))
                s.merge(["clip": call["clip"], "comp": call["comp"], "called": call["called"], "look": look, "project": .string(try call.projectID())].compactMapValues { $0 }) { _, b in b }
                throw Detour(op: op, args: s, note: "A ChimeraFX look is put on by apply_look, so that was used.")
            }
            if ["mask", "masks", "masking"].contains(Easing.key(list[0].name)), let d = call.handed(to: "add_mask", without: "effect", [:], "A mask is no effect, so add_mask was used.") { throw d }
            // What every clip has needs no effect.
            let own = Words.known(list[0].name, kinds) == nil, given = list[0].settings.merging(settings.merging(call.rest) { a, _ in a }) { a, _ in a }
            // (A “screen” can be one with lines and dots, too.)
            if own, kind(list[0].name)?.arg == "blend", Easing.key(list[0].name) != "screen", let d = try property("blend", given.merging(["value": .string(list[0].name)]) { $1 }, for: list[0].name, call) { throw d }
            if let p = Words.portion(list[0].name, { _, of in ["volume", "opacity", "transparency"].contains(Easing.key(of)) }), let d = try property(p.of, ["value": .string(p.how)], call) { throw d }
            // “Black background” on a text is the box behind its words.
            if own, given.isEmpty, list[0].preset ?? preset == nil, !call.has("mask"), let c = backing(list[0].name), let on = try? call.finder(call.project()).editable(), !on.isEmpty, on.allSatisfy({ $0.kind == .text }),
                let d = call.handed(to: "set", without: "effect", ["set": ["boxColor": .string(c)], "called": .null], "“\(list[0].name)” is no effect: a text has a “boxColor” behind its words, so set was used.") { throw d }
            // “Slight zoom in” is the slow one, and how much of it.
            if own, let p = Words.portion(list[0].name, { _, of in ["zoom", "zoomin", "zoomout"].contains(Easing.key(of)) }), case let w = Easing.key(p.of) == "zoomout" ? "zoom out" : "zoom in", let d = try property(w, given, call) ?? habit(w, given.merging(["amount": .string(p.how)]) { a, _ in a }, call) { throw d }
            let all = given.merging((list[0].preset ?? preset).map { ["preset": .string($0)] } ?? [:]) { a, _ in a }
            if own || said[Easing.key(list[0].name)] != nil, let d = try property(list[0].name, all, call) { throw d }
            if own, let d = habit(list[0].name, all, call) { throw d }
        } else if case let own = list.contains(where: { w in w.settings.keys.contains { n in times[Easing.key(n)] != nil && Words.known(w.name, kinds).map { Settings.named(n, nil, $0) == nil } ?? false } }), own || list.contains(where: { isElse($0.name) }), let batch = Op.find("batch") {
            // “Fade in, vhs” is a movement and an effect: each goes its own way, with what is said of it.
            // (First what holds all the time: a fade goes to the opacity that the clip has.)
            func holds(_ w: Wanted) -> Bool { properties[Easing.key(w.name)] != nil || said[Easing.key(w.name)] != nil }
            let steps: [JSON] = (list.filter(holds) + list.filter { !holds($0) }).map { w in
                var a = call.asked, s = w.settings
                s.merge(settings.merging(call.rest) { a, _ in a }.filter { n, _ in isFor(n, w.name, of: list.map(\.name)) }) { a, _ in a }
                (a["op"], a["effect"], a["settings"], a["preset"]) = ("add_effect", .string(w.name), s.isEmpty ? nil : .object(s), .str(w.preset ?? preset))
                return .object(a.filter { $0.value != .null })
            }
            throw Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": .array(steps)], note: "\(own ? "Some of these have times of their own" : "Not all of these are effects"), so each was put on by itself.")
        }
        // (Times beside a setting that moves are those of its movement.)
        let both = list.count == 1 ? try reach(call) : [:]
        if list.count == 1, case let own = list[0].settings.merging(settings.merging(both, uniquingKeysWith: { a, _ in a }), uniquingKeysWith: { a, _ in a }), own["from"] != nil || own.merging(call.rest, uniquingKeysWith: { a, _ in a }).contains(where: { $1.object != nil }), case let on = try call.finder(call.project()).editable(), let d = try? def(list[0].name, kinds, "effect", over: on.first { $0.kind.isVisual } ?? on.first) {
            let beside = Dictionary(call.rest.filter { both[$0.key] == nil }.map { (["from": "start", "at": "start", "to": "end"][$0.key] ?? $0.key, $0.value) }) { a, _ in a }
            if let x = moved(d, as: d.id, named: list[0].name, own.merging(beside) { a, _ in a }, list[0].preset ?? preset, on: on, call) { throw x }
        }
        if let d = try part(&list, &settings, preset, inside: call.has("mask"), call) ?? whole(list, settings, preset, call) { throw d }
        let finder = try call.finder(try call.project()), on = try finder.editable(), mask = try call.text("mask"), called = try call.text("called")
        if list.count > 1, let called { call.warn("“called” names one effect, and these are \(list.count), so “\(called)” was ignored.") }
        // One name is one effect for all of them, and "grain" is for the pictures when there are any.
        let first = on.first { $0.kind.isVisual } ?? on.first
        if list.count == 1 {
            // A clip of one color shows the picture of a generator; over others it lies as a clip of its own.
            if on.allSatisfy({ $0.kind == .solid }) { kinds.insert(.generator) }
            do { _ = try def(list[0].name, kinds, "effect", over: first) } catch let e as Elsewhere {
                if e.place.command == "add_generator" { throw try over(on, finder, e.place, list[0], settings.merging(call.rest) { a, _ in a }, preset, call) }
                if let d = handed(over: e.place, list[0].settings.merging(settings) { a, _ in a }, list[0].preset ?? preset, call) { throw d }
                throw CommandError(e.description)
            } catch let e as CommandError where on.count > 1 && !["freeze_frame", first?.label ?? ""].contains(where: e.message.contains) && (isAll(call) || on.allSatisfy { $0.kind == first?.kind }) {
                // (What is offered for one of them is for the others, too, unless it is about that one.)
                throw CommandError(e.message.replacingOccurrences(of: "\"clip\": \"\(first?.id ?? "")\"", with: "\"clip\": \(call["clip"]?.string() ?? "\"all\"")"))
            }
        }
        settings = call.takeRest().reduce(into: settings) { $0[$1.name] = $1.value }
        // Where one works a second one finds nothing left to do, so it is the first that is changed.
        if list.count == 1, let d = try? def(list[0].name, kinds, "effect", over: first), d.stage == .shaky, case let had = on.compactMap({ k in k.effects.first { $0.type == d.id && $0.enabled }.map { (clip: k, effect: $0.id) } }), !had.isEmpty, had.count == on.filter({ $0.kind == .video }).count {
            let s = list[0].settings.merging(settings) { a, _ in a }, ready = list[0].preset ?? preset, who = "\(Finder.some(had.map(\.clip), 4)) \(had.count == 1 ? "has" : "have") \(d.name)\(had.count == 1 ? " (\(had[0].effect))" : "") already, and a second one would do nothing"
            let rest = on.filter { $0.kind != .video }, other = rest.isEmpty || isAll(call) ? "" : " \(Finder.some(rest)) can't have it."
            if !s.isEmpty || ready != nil || mask != nil || called != nil, let x = call.handed(to: "set_effect", without: "effect", ["clip": .string(had.map(\.clip.id).joined(separator: ", ")), "effect": .string(d.id), "settings": .object(s), "preset": .str(ready)], "\(who), so \(had.count == 1 ? "that one was" : "those were") changed.\(other)") { throw x }
            return CommandResult("Nothing was added: \(who).\(other) To change it: \(Show.call("set_effect", ["project": .string(try call.projectID()), "clip": .string(had.map(\.clip.id).joined(separator: ", ")), "effect": .string(had.count == 1 ? had[0].effect : d.id), "settings": ["smoothness": 80]])).", data: Editing.data(had.map(\.clip.id), ["effect": .string(had[0].effect)]))
        }
        var given: Set<String> = []
        /// Clips that have just this effect already, and which one it is.
        struct There: Error { var had: [(clip: Clip, effect: ID)]; var name: String }
        func change(_ p: inout Project) throws -> (([(clip: ID, changes: [String])], [ID], ID, Project), String) {
            let f = try call.finder(p), clips = try f.editable()
            var done: [(clip: ID, changes: [String])] = [], ids: [ID] = [], odd: [(clip: Clip, effect: String)] = [], small = odd, had: [(clip: Clip, effect: ID)] = []
            given = []
            for k in once(clips, call) {
                var said: [String] = []
                for w in list {
                    let settings = w.settings.merging(settings.filter { list.count == 1 || isFor($0.key, w.name, of: list.map(\.name)) }) { a, _ in a }, name = Words.fitting(w.name, settings), d = try def(name, kinds, "effect", over: first ?? k)
                    // With "all" the ones it can't work on are left out.
                    if clips.count > 1, d.kind == .audio ? !k.kind.hasAudio : !k.kind.isVisual || d.stage == .shaky && k.kind != .video { odd.append((k, d.name)); continue }
                    if isSmall(k, for: d, beside: clips) { small.append((k, d.name)); continue }
                    let m = try mask.map { m -> ID in
                        guard let x = k.masks.first(where: { $0.id == m || Easing.key($0.name) == Easing.key(m) }) else { throw CommandError("\(k.label) has no mask “\(m)”.\(k.masks.isEmpty ? " Add one with add_mask." : " It has: \(k.masks.map(\.id).joined(separator: ", ")).")") }
                        return x.id
                    }
                    if let m { tellTaken(m, by: d.name, k, call) }
                    let r = try add(name, settings, preset: w.preset ?? preset, mask: m, called: list.count == 1 ? called : nil, kinds: kinds, like: first, once: true, second: clips.contains { $0.effects.contains { $0.type == d.id } }, to: k.id, f.comp.id, call, in: &p)
                    // (“Brightness, contrast” are two settings of one effect, which got both with the first.)
                    if r.text.isEmpty { if k.effects.contains(where: { $0.id == r.id }) { had.append((k, r.id)) } else if list.filter({ $0.name == w.name }).count > 1 { call.warn("“\(w.name)” stands there more than once, and was put on once.") }; continue }
                    said.append(r.text)
                    ids.append(r.id)
                    given.formUnion(r.set)
                }
                if !said.isEmpty { done.append((k.id, said)) }
            }
            if done.isEmpty, !had.isEmpty { throw There(had: had, name: try def(list[0].name, kinds, "effect", over: first).name) }
            if done.isEmpty { throw CommandError("None of these clips can have that effect: \(Finder.some(clips)).") }
            if !had.isEmpty, list.count == 1 { call.warn("\(Finder.some(each(had))) had it already and didn't get a second one.") } else if !had.isEmpty {
                let there = each(had).map { k in "\(k.label) had \(Read.list(had.filter { $0.clip.id == k.id }.compactMap { h in k.effects.first { $0.id == h.effect } }.map(k.called))) already" }
                call.warn("\(Read.list(there)), so \(had.count == 1 ? "that one wasn't" : "those weren't") added again.")
            }
            // (That the music of "all" has no picture goes without saying.)
            if !odd.isEmpty, !isAll(call) { call.warn(list.count == 1 ? "\(Finder.some(each(odd))) can't have it and stayed as \(odd.count == 1 ? "it was" : "they were")." : "\(Read.list(each(odd).map { k in "\(k.label) can't have \(Read.list(odd.filter { $0.clip.id == k.id }.map(\.effect), "or"))" })).") }
            for n in Set(small.map(\.effect)).sorted() { call.warn("\(n) is a frame for whole pictures, so \(Finder.some(small.filter { $0.effect == n }.map(\.clip))) didn't get it.") }
            return ((done, ids, f.comp.id, p), "Add \(used(ids, p.comp(f.comp.id)).map(\.name).joined(separator: ", "))")
        }
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project)
        do { (done, ids, comp, p) = try call.edit(change) } catch let t as There {
            // Sent once more. Nobody means to see it twice, and a small model had five of them on a clip in the end.
            let a = t.had[0], clips = each(t.had), one = clips.count == 1, e = a.clip.effects.first { $0.id == a.effect }, f = try call.finder(try call.project())
            let way: [String: JSON] = start(e, on: a.clip, f.project, f.comp) ?? ["settings": Settings.other(e)], who: [String: JSON] = ["project": .string(f.project.id), "clip": .string(one ? a.clip.id : clips.map(\.id).joined(separator: ", ")), "effect": .string(one ? a.effect : t.name)]
            return CommandResult("Nothing was added: \(Finder.some(clips)) \(one ? "has" : "have") \(list.count == 1 ? "\(t.name)\(one ? " (\(a.effect))" : "")" : "these effects") already, with just these settings. To change it: \(Show.call("set_effect", .object(who.merging(way) { $1 }))). For a second one on top of it give that \(called == nil ? "a" : "another") name, with “called”.",
                                 data: Editing.data(clips.map(\.id), ["effect": .string(a.effect), "effects": .list(t.had.map(\.effect))]))
        }
        let c = p.comp(comp), k = done.compactMap { c?.clip($0.clip) }, d = used(ids, c)
        // (The same one on several clips has an id on each of them, so none is named.)
        let what = done.count == 1 ? done[0].changes.joined(separator: ", ") : d.count > 1 ? d.map(\.name).joined(separator: ", ") : done[0].changes[0].replacingOccurrences(of: " (\(ids[0]))", with: "").replacingOccurrences(of: "(\(ids[0]), ", with: "(")
        // Where one of them had something already, each is told with what it got.
        let same = Set(k.map { k in k.effects.filter { ids.contains($0.id) }.map(\.type) }).count < 2
        let got = same ? "\(what) to \(Finder.some(k))" : Read.list(k.compactMap { k in done.first { $0.clip == k.id }.map { "\($0.changes.joined(separator: ", ")) to \(k.label)" } })
        noise(list.map(\.name), k, p, call)
        look(for: ids, p, comp, call)
        if let k = k.first(where: { k in k.effects.contains { ids.contains($0.id) && $0.type == "reverb" } }), let s = Timeline.slowedSpeed(k) {
            call.warn("It is deeper, but as fast as before. For the slowed sound: \(Show.call("set", ["project": .string(p.id), "clip": .string(k.id), "speed": .number(s)])).")
        }
        if list.count == 1, Easing.key(list[0].name).hasPrefix("nightcore"), let k = k.first(where: { $0.kind.hasSourceTime && $0.keepPitch && !$0.hasTimeCurve && $0.speed < 1.03 }) {
            call.warn("It is higher, but as fast as before. Nightcore is faster as well: \(Show.call("set", ["project": .string(p.id), "clip": .string(k.id), "speed": 1.25])).")
        }
        // Its settings as they are now, so that they can be tweaked without asking first.
        let e = k.first?.effects.first { $0.id == ids.first }
        let more = d.count == 1 ? d[0].allParams.filter { !given.contains($0.id) }.map { s in "\(s.id) \(Show.value(e?.params[s.id]?.value ?? s.def, s))" } : []
        let presets = d.count == 1 && !given.contains("preset") ? d[0].presets.prefix(6).map(\.name) : []
        return CommandResult("Added \(got).\(more.isEmpty ? "" : " \(given.isEmpty ? "Settings" : "Other settings") now: \(more.joined(separator: ", ")).")\(presets.isEmpty ? "" : " Presets: \(presets.joined(separator: ", ")).")",
                             data: Editing.data(done.map(\.clip), ["effect": .str(ids.first), "effects": .list(ids)]))
    }

    /// “Noise reduction” is said of a picture and of a voice. The picture was cleaned, so where something is heard the other one is told.
    static func noise(_ names: [String], _ clips: [Clip], _ p: Project, _ call: Call) {
        guard names.contains(where: { n in !["reduceNoise", "Reduce Noise"].contains(n) && Words.known(n, [.filter])?.id == "reduceNoise" && Words.known(n, [.audio])?.id == "voiceIsolation" }) else { return }
        let on = clips.filter { k in k.effects.contains { $0.type == "reduceNoise" } && !k.effects.contains { $0.type == "voiceIsolation" } && p.comps.contains { $0.clip(k.id) != nil && p.isHeard(k, in: $0) } }
        if !on.isEmpty { call.warn("It cleans the picture. For noise behind a voice: \(Show.call("add_effect", ["project": .string(p.id), "clip": .string(on.map(\.id).joined(separator: ", ")), "effect": "voiceIsolation"])).") }
    }

    /// What these effects of clips are, each once.
    private static func used(_ ids: [ID], _ c: Comp?) -> [EffectDef] {
        let types = c?.clips.flatMap(\.effects).filter { ids.contains($0.id) }.map(\.type) ?? []
        return types.enumerated().filter { i, t in types.firstIndex(of: t) == i }.compactMap { EffectRegistry.shared[$0.element] }
    }

    // MARK: What effects count on

    static func needs(_ e: Effect) -> Set<EffectNeed> {
        guard e.enabled, let d = EffectRegistry.shared[e.type] else { return [] }
        return d.needs(d.values(e.params.mapValues(\.value)))
    }

    /// Effects, and properties with an expression, that wait in vain for beats or sound: bars that should follow the music of a silent video look like
    /// a mistake.
    struct Wait {
        let needs: Set<EffectNeed>, comp: Comp
        var names: [String] = [], clips: [Clip] = []

        /// "Beat Pulse: It waits for beats, …", with the command that brings them when the project has something to play.
        func item(_ p: Project, _ level: Check.Item.Level = .hint, clips named: Bool = false) -> Check.Item {
            let fix = supply(p), how = fix != nil ? "" : needs.contains(.sound) ? " add_clip with a sound file brings music." : " Add music first, then analyze_media with \"markers\": true."
            return Check.Item(level: level, text: "\(named ? "\(Finder.some(clips, 4)), " : "")\(names.joined(separator: ", ")): \(EffectNeed.tell(needs))\(how)", clips: clips.map(\.id), time: clips.first?.start, fix: fix)
        }

        /// Beats are marked in the song that plays; otherwise a song has to come first, or the sound of a video has some.
        private func supply(_ p: Project) -> JSON? {
            let heard = p.music(for: comp)
            func mark(_ m: MediaItem) -> JSON { ["op": "analyze_media", "project": .string(p.id), "media": .string(m.id), "find": "beats", "markers": true] }
            if needs.contains(.beats), let s = heard.first(where: { $0.kind == .audio }) { return mark(s) }
            if let s = p.media.first(where: { $0.kind == .audio }) { return ["op": "add_clip", "project": .string(p.id), "media": .string(s.id), "at": 0, "end": "end", "fadeOut": 2] }
            return needs.contains(.sound) ? nil : heard.first.map(mark)
        }
    }

    /// All that wait, or only what came or changed since `old` (a copy of what was there already is no news).
    static func waiting(_ p: Project, since old: Project? = nil, where on: (Clip) -> Bool = { _ in true }) -> [Wait] {
        let before = Dictionary((old?.comps ?? []).flatMap(\.clips).map { ($0.id, $0) }) { a, _ in a }
        lazy var known = before.values.flatMap(\.effects)
        lazy var formulas = Set(before.values.flatMap { $0.props.values.compactMap(\.expression) })
        var out: [Wait] = []
        for c in p.comps {
            func add(_ needs: Set<EffectNeed>, _ name: String, _ k: Clip) {
                let i = out.firstIndex { $0.needs == needs && $0.comp.id == c.id } ?? out.count
                if i == out.count { out.append(Wait(needs: needs, comp: c)) }
                if !out[i].names.contains(name) { out[i].names.append(name) }
                if out[i].clips.last?.id != k.id { out[i].clips.append(k) }
            }
            for k in c.clips where k.enabled && before[k.id] != k && on(k) {
                for e in k.effects where before[k.id]?.effects.contains(e) != true {
                    let needs = p.missing(e, in: c)
                    if !needs.isEmpty, !known.contains(where: { $0.type == e.type && $0.params == e.params }) { add(needs, EffectRegistry.shared[e.type]?.name ?? e.type, k) }
                }
                for (n, q) in k.props.sorted(by: { $0.key < $1.key }) {
                    guard let x = q.expression, x.contains("eat("), !formulas.contains(x), !c.markers.contains(where: { $0.kind == .beat }) else { continue }
                    if case let hears = x.contains("audio("), !hears || !p.hears(c) { add(hears ? [.beats, .sound] : [.beats], "The \(n) of \(k.id)", k) }
                }
            }
        }
        return out
    }

    /// Says when nobody and nothing stands out where effects that were just added or changed look for it, and when there is nothing to steady. Only the picture tells that.
    static func look(for ids: [ID], _ p: Project, _ comp: ID, _ call: Call) {
        if let k = p.comp(comp)?.clips.first(where: { k in k.slowMotion == .repeatFrames && k.playsVideo(in: p) && k.effects.contains { e in ids.contains(e.id) && EffectRegistry.shared[e.type]?.slows == true } }) {
            call.warn("Where it slows \(k.id) down, frames show several times. New ones in between: \(Show.call("set", ["project": .string(p.id), "clip": .string(k.id), "slowMotion": "opticalFlow"])).")
        }
        let list = (p.comp(comp)?.clips ?? []).flatMap { k in k.effects.filter { ids.contains($0.id) && ($0.type == Steadying.effect || !needs($0).isDisjoint(with: [.subject, .face])) }.map { (clip: k, effect: $0) } }
        for (k, e) in list.prefix(3) {
            let t = k.start + k.duration / 2
            if let c = p.comp(comp), let n = (try? call.engine.tools.frame(p, comp, at: t, side: 1280))?.notes[e.id] { call.warn("\(Check.whose(e.id, c).name) at \(Show.time(t)): \(n)") }
        }
    }


    /// What every clip has of its own, with an example: nobody needs an effect for it.
    private static let properties: [String: JSON] = ["fit": "fill", "scale": 120, "size": 120, "zoom": 120, "opacity": 50, "transparency": 50, "speed": 0.5, "slowmotion": 0.5, "volume": 50, "position": "center", "rotation": 10, "rotate": 10, "anchor": "0, 0",
                                                     "blend": "screen", "blendmode": "screen", "mute": true, "muted": true, "reverse": true, "reversed": true, "backwards": true, "duration": 2]

    private static let zooms = ["zoomin": "in", "zoomout": "out", "slowzoom": "in", "zoomeffect": "in"]
    private static let proper = ["zoom": "scale", "transparency": "opacity", "slowmotion": "slowMotion", "rotate": "rotation", "backwards": "reversed"]

    /// "louder" and "slower" are said of a clip, and mean its volume and its speed: how many times what it is now.
    private static let said: [String: (name: String, by: Double)] = [
        "louder": ("volume", 1.5), "quieter": ("volume", 0.5), "softer": ("volume", 0.5), "slower": ("speed", 0.5), "slowed": ("speed", 0.5), "sloweddown": ("speed", 0.5), "slowdown": ("speed", 0.5),
        "faster": ("speed", 2), "spedup": ("speed", 2), "speedup": ("speed", 2), "timelapse": ("speed", 8), "hyperlapse": ("speed", 8), "bigger": ("scale", 1.2), "larger": ("scale", 1.2), "smaller": ("scale", 0.8)]

    /// Of a voice "louder" is an effect, and of a song "slowed": these go on. `usual` is what to say when nobody said how much.
    private static func said(_ w: String, _ call: Call) throws -> (name: String, by: Double, usual: CommandError)? {
        let k = Easing.key(w), p = try call.project(), f = try call.finder(p)
        guard let (name, by) = said[k], let on = try? f.editable(), !on.isEmpty else { return nil }
        let sound = on.allSatisfy { $0.kind == .audio }
        if k == "louder" && on.allSatisfy({ Voices.isVoice($0, f.comp, p) }) || k == "slowed" && sound { return nil }
        let one = on.count == 1 ? on[0] : nil, now: Double = name == "speed" ? one?.speed ?? 1 : (one.map { $0.prop(name) }).flatMap { $0.isAnimated ? nil : $0.value.components?.first } ?? 100
        let new = now * (sound && by == 2 ? 1.25 : by), most = name == "volume" ? 400.0 : .infinity
        return (name, by, lacks(name, .number(new), f, on, call) ?? CommandError("“\(w)” is no effect: every clip has a \(name). \(Show.call("set", ["project": .string(p.id), "clip": call["clip"] ?? "all", "set": [name: .number((min(most, new) * 100).rounded() / 100)]]))"))
    }

    /// What `set` says when none of these clips has such a property: a text has no volume, and a sound no size. (Tried on a copy.)
    private static func lacks(_ name: String, _ v: JSON, _ f: Finder, _ clips: [Clip], _ call: Call) -> CommandError? {
        let told = call.warnings, s = Setter(call: call, comp: f.comp.id)
        defer { call.hush(to: told) }
        var p = f.project, why: CommandError?
        for k in clips { do { _ = try s.set(k.id, name, v, in: &p); return nil } catch { why = why ?? CommandError("\(error)") } }
        return why
    }

    /// What else the value of such a property is called.
    private static let goals: [String: [String]] = ["scale": ["zoom", "size", "factor"], "size": ["scale", "zoom"], "rotation": ["rotate", "angle", "degrees", "turn"], "opacity": ["alpha"], "volume": ["gain", "loudness"], "speed": ["rate", "factor"],
                                                    "slowmotion": ["slow", "motion", "speed", "rate", "factor"], "blend": ["mode"], "blendmode": ["blend", "mode"], "fit": ["mode"]]

    /// An effect called like a property of the clip: that is set, or moved when a second value, a time or an ease is there. All that was given goes
    /// along, each by its name and in the same order every time: values are values, times are times, and what is missing is what the clip has now.
    private static func property(_ w: String, _ settings: [String: JSON], on: Bool? = nil, for wanted: String? = nil, _ call: Call) throws -> Detour? {
        // {"effect": "zoom", "direction": "out"} is “zoom out”.
        let ways = ["in": "zoom in", "zoomin": "zoom in", "out": "zoom out", "zoomout": "zoom out", "slow": "slow zoom", "slowly": "slow zoom"]
        func way(_ n: String) -> String? { ["direction", "type", "mode", "preset", "way", "style", "speed"].contains(Easing.key(n)) ? settings[n]?.text.flatMap { ways[Easing.key($0)] } : nil }
        if Easing.key(w) == "zoom", let n = settings.keys.sorted().first(where: { way($0) != nil }), let zoom = way(n) {
            let rest = settings.filter { $0.key != n }
            call.forget("preset")
            return try property(zoom, rest, on: on, call) ?? habit(zoom, rest, call)
        }
        let fits = ["fill": "fill", "cover": "fill", "fillframe": "fill", "contain": "fit", "stretch": "stretch"], way = fits[Easing.key(w)], w = way == nil ? w : "fit"
        // “Louder” and “zoom in” are said of a property as well, and which way it goes.
        let word = on == nil ? try said(w, call) : nil, zoom = zooms[Easing.key(w)], k = word?.name ?? (zoom == nil ? Easing.key(w) : "zoom")
        guard let usual = properties[k], let animate = Op.find("animate") else { return nil }
        let f = try call.finder(try call.project()), clips = try f.editable(), long = clips.map(\.duration).max() ?? 0
        var name = proper[k] ?? word?.name ?? w, note = "", left: [String] = []
        let what = "“\(wanted ?? w)” is no effect: every clip has \(wanted != nil ? "a “\(w)”" : word == nil && zoom == nil ? "it" : "a \(name)")"
        // (Another value than the one that a clip has anyway, for the example.)
        let others: [String: JSON] = ["position": [100, 50], "anchor": [50, 0], "duration": 3], other = others[k]
        if let e = lacks(name, other ?? usual, f, clips, call) { throw e }
        let id = Easing.key(name), own = [k, id] + (goals[id] ?? []), vague = ["amount", "strength", "intensity"] + (word == nil ? [] : ["by", "percent", "percentage"]), isRate = ["speed", "slowmotion"].contains(k), moves = usual.double != nil && !isRate && k != "duration" || ["position", "anchor"].contains(k)
        var from: JSON?, to: JSON?, when: [String: JSON] = [:], rest: [(name: String, value: JSON)] = way.map { [("fit", .string($0))] } ?? []
        // "start_scale" is a value, “start” a time.
        let sides = ["start": "from", "from": "from", "begin": "from", "initial": "from", "min": "from", "end": "to", "to": "to", "final": "to", "target": "to", "max": "to"]
        for (n, v) in settings.sorted(by: { $0.key < $1.key }) {
            let isLoud = id == "volume" && ["db", "decibel", "decibels"].contains(Easing.key(n)), u = isLoud ? Read.number(v).map { (name: n, value: .string("\($0.value.short)dB")) } : Call.unit(n, v), n = u?.name ?? n, v = u?.value ?? v, key = Easing.key(n), words = Op.words(n), side = words.filter { !own.contains($0) }
            let arg = own.contains(key) || key == "value" ? "" : key == "delay" ? "start" : side.count == 1 && words.count > 1 ? sides[side[0]] ?? animate.arg(side[0])?.name ?? "" : animate.arg(n)?.name ?? ""
            switch arg {
            case "from": from = from ?? v
            case "to": to = to ?? v
            case "start", "end", "duration", "ease", "loop", "keyframes": when[arg] = when[arg] ?? v
            default: rest.append((n, v))
            }
        }
        for n in ["ease", "loop"] where ["none", "no", "off", "false"].contains(Easing.key(when[n]?.text ?? "")) { when[n] = nil }
        if when["duration"].flatMap(Read.number)?.value == 0 { when["duration"] = nil }
        func take(_ names: [String]) -> (name: String, value: JSON)? { rest.firstIndex { Op.words($0.name).allSatisfy(names.contains) }.map { rest.remove(at: $0) } }
        /// A value as it would be read for a clip, and what the clip has now.
        func read(_ v: JSON, _ c: Clip) -> (new: Value, now: Value)? {
            guard let s = Finder.slot(name, c, value: v, note: { _ in }) else { return nil }
            let q = s.prop(c), now = q.keys.isEmpty ? q.value : q.keyed(at: 0, path: false)
            return (try? Read.value(v, s.reading, old: s.reading(now), name: s.name, f.scene(c), note: { _ in })).map { (s.merged($0, over: now), now) }
        }
        func isNow(_ v: JSON) -> Bool { let all = clips.compactMap { read(v, $0) }; return !all.isEmpty && all.allSatisfy { $0.new == $0.now } }
        func isSame(_ a: JSON, _ b: JSON) -> Bool { clips.contains { c in read(a, c).flatMap { x in read(b, c).map { $0.new == x.new } } ?? false } }
        func second(_ j: JSON?) -> Double? { j.flatMap { TimeText.read($0, rate: f.comp.rate, length: long) } }

        var goal = take([k]) ?? take([id]) ?? take(own) ?? take(own + ["value", "goal", "level", "percent", "percentage", "db", "decibel", "decibels"]) ?? take(own + vague)
        if goal == nil, from == nil, to == nil, ["position", "anchor", "scale"].contains(k) {
            // x and y together are a place, and one of them is a property of its own.
            let x = take(["x"]), y = take(["y"])
            if let x, let y { goal = ("x", .array([x.value, y.value])) } else if let one = x ?? y { (name, goal) = (k == "position" ? one.name : "\(k).\(one.name)", one) }
        }
        if usual == .bool(true) { goal = goal ?? take(["enabled"]) ?? take(["on"]) ?? take(["active"]) ?? (name, .bool(on ?? true)) }
        // The only one there is, whatever it is called.
        if goal == nil, to == nil, rest.count == 1, case let x = rest[0], !Setter.known.contains(Easing.key(x.name)), clips.contains(where: { read(x.value, $0) != nil }) || !moves && (usual.double == nil) == (Read.number(x.value) == nil) { goal = rest.removeFirst() }
        // (Larger by 0 is no size, and “strong” is none that a picture can have.)
        if let g = goal, id == "scale" && vague.contains(Easing.key(g.name)) && Read.number(g.value)?.value == 0 || moves && Read.degree(g.value.text ?? "") != nil && !clips.contains(where: { read(g.value, $0) != nil }) { goal = nil; left.append(g.name) }
        if k == "transparency" {
            // (It is opacity, counted from the other end.)
            func turned(_ v: JSON) -> JSON { Read.number(v).map { n in .string("\((100 - (n.unit.isEmpty && n.value <= 1 ? n.value * 100 : n.value)).tidy)%") } ?? v }
            (from, to, goal) = (from.map(turned), to.map(turned), goal.map { ($0.name, turned($0.value)) })
        }
        let a = second(when["start"]), b = second(when["end"]), isOpen = goal.map { isNow($0.value) } ?? true, last = long + f.comp.frame / 2
        if moves, from == nil, to == nil {
            // A “start” after the end of the clip is a value. So are both when there is no other and they are no times of it, or parts of one, like 1 and 1.2.
            let both = [a ?? -1, b ?? -1], parts = both.allSatisfy { $0 >= 0 && $0 <= (id == "scale" ? 3 : 1) } && (id != "scale" || both.contains { $0 != $0.rounded() }), times = a ?? last < b ?? 0 && b ?? last < last
            if when["start"] != nil && a ?? long >= long || isOpen && when["end"] != nil && (when["start"] == nil ? b ?? last >= last : !times || parts) {
                // (Nothing grows from a size of 0 by accident.)
                (from, to, when["start"], when["end"]) = (id == "scale" && a == 0 ? nil : when["start"], when["end"], nil, nil)
            }
        } else if let g = goal, !isOpen, when.keys.allSatisfy({ $0 == "ease" }), let x = from, let y = to, let a = second(x), let b = second(y), a >= 0, a < b, b < last, !isSame(y, g.value) {
            // "scale": 120, "from": 1, "to": 3
            (when["start"], when["end"], from, to) = (x, y, nil, nil)
        }
        // A zoom by 20 is one to 120%, and no picture of a fifth of its size. “Quieter” by 20 is a fifth less than now, and “slower” by 2 half as fast. So is a value that goes the other way than the word.
        let up = word.map { $0.by > 1 } ?? (zoom == "in" ? true : k == "slowmotion" ? false : nil), times = ["factor", "multiplier", "times", "ratio", "by"]
        func gain(_ v: JSON) -> Double {
            if isRate {
                let new: Double = (try? Setter.speed(v, note: { _ in })) ?? 1, now: Double = clips.first?.speed ?? 1
                return new - now
            }
            guard let x = clips.lazy.compactMap({ read(v, $0) }).first else { return 0 }
            let new: Double = x.new.components?.first ?? 0, now: Double = x.now.components?.first ?? 0
            return new - now
        }
        if zoom == "in", goal == nil, from == nil, let t = to, gain(t) < 0 { (goal, to) = (("to", t), nil) }
        if let g = goal, let n = Read.number(g.value), case let key = Easing.key(g.name), case let isOdd = up.map({ gain(g.value) * ($0 ? 1 : -1) < 0 }) ?? false {
            let much = n.unit.isEmpty && abs(n.value) < 1 ? n.value * 100 : n.value, more = up == false ? -abs(much) : much, isPlain = ["", "x"].contains(n.unit)
            let ways = ["volume": ("louder", "quieter"), "speed": ("faster", "slower"), "slowmotion": ("faster", "slower")][id] ?? ("larger", "smaller"), was = " “\(g.name)” \(g.value.text ?? "") was read as "
            if word != nil, id == "volume", n.unit == "db" {
                goal = (g.name, .string("*=\((pow(10, (up == false ? -1 : 1) * abs(n.value) / 20) * 1000).rounded() / 1000)"))
                note += " “\(g.name)” was read as \(abs(n.value).short) dB \(up == false ? ways.1 : ways.0)."
            } else if id == "scale" || word != nil, vague.contains(key) || isOdd, ["", "%"].contains(n.unit), abs(more) >= (isRate ? 10 : 5), abs(more) < 100 {
                let there = isRate ? clips.allSatisfy { [1, 1 + more / 100].contains($0.speed) } : clips.allSatisfy { c in read("100%", c).map { [$0.new, id == "scale" ? .point(Vec2(100 + more, 100 + more)) : .number(100 + more)].contains($0.now) } ?? true }
                goal = (g.name, .string(there ? "\((100 + more).tidy)%" : "*=\((1 + more / 100).tidy)"))
                note += was + "\(abs(more).tidy.short)% \(more < 0 ? ways.1 : ways.0)."
            } else if up == false, isPlain, n.value > 1, n.value <= 16 || n.unit == "x", isOdd || times.contains(key) {
                goal = (g.name, k == "slowmotion" ? .number((1 / n.value).tidy) : .string("*=\((1 / n.value).tidy)"))
                note += was + "\(n.value.short) times \(ways.1)."
            } else if word != nil, isPlain, n.value > 0, times.contains(key) { goal = (g.name, .string("*=\(n.value.tidy)")) }
        }
        // (“Strong” is said of the movement that comes ready-made, and “a bit louder” is as much as is usual.)
        if word != nil || zoom != nil, let t = goal?.value.text, Read.degree(t) != nil || Read.change(t) != nil { if zoom != nil, when.isEmpty, from == nil, to == nil { return nil }; goal = nil }
        // A zoom out begins large and ends as the clip is now.
        var sample: [String: JSON] = [:]
        func isWay(_ v: JSON) -> Bool { ["in", "out", "zoomin", "zoomout"].contains(Easing.key(v.text ?? "")) }
        if k == "zoom", let side = goal.flatMap({ isWay($0.value) ? $0 : nil }) ?? take(["direction"]) ?? take(["type"]) ?? take(["mode"]) ?? zoom.map({ (name: "", value: .string($0)) }) {
            if side.name == goal?.name { goal = nil }
            let seen = clips.compactMap { read("100%", $0)?.now }, now = seen.first.flatMap { n in seen.allSatisfy { $0 == n } ? n.point.x == n.point.y ? .number(n.point.x) : n.json : nil }
            if from != nil || to != nil || !isWay(side.value) { if !side.name.isEmpty { left.append(side.name) } } else if Easing.key(side.value.text ?? "").hasSuffix("out"), let now {
                if let g = goal, let big = Read.number(g.value), big.value > (big.value < 10 ? 1 : 100) { (from, to, goal) = (g.value, now, nil) } else if goal == nil { sample = ["from": usual, "to": now] }
            }
            // (Whichever way it goes, it goes: that is a movement.)
            if zoom != nil, let g = goal { (to, goal) = (g.value, nil) }
        }
        if let g = goal, let t = to { if from == nil, !vague.contains(Easing.key(g.name)) { from = g.value } else if !isSame(g.value, t) { left.append(g.name) } }
        to = to ?? goal?.value
        if when.count == 1, a == 0, from == nil { when["start"] = nil }
        let go = moves && (from != nil || to != nil && goal == nil || !when.isEmpty)
        // What else a clip has is set with it. The rest is nothing that it has.
        var more: [String: JSON] = [:]
        for x in rest where !["enabled", "visible", "active"].contains(Easing.key(x.name)) || x.value.bool != true {
            let key = Easing.key(x.name), isMiddle = ["zoom", "rotate", "rotation"].contains(k) && ["x", "y", "pivot", "origin"].contains(key), isSound = id == "opacity" && to == nil && ["fadein", "fadeout"].contains(key)
            if !isMiddle, !isSound, ["blend", "blendmode", "blending", "fit", "fadein", "fadeout", "crop", "flip"].contains(key) || clips.contains(where: { Finder.slot(x.name, $0, value: x.value, note: { _ in })?.owner == .clip }) { more[x.name] = x.value } else { left.append(x.name) }
        }
        left += (go ? [] : when.keys.sorted()) + ["mask", "called"].filter(call.has) + (on == false && usual != .bool(true) ? ["enabled"] : [])
        var who: [String: JSON] = ["clip": call["clip"] ?? .string(clips.map(\.id).joined(separator: ", ")), "except": call["except"], "comp": call["comp"]].compactMapValues { $0 }
        // (Of "all" only those that have it can move.)
        if go, isAll(call), case let some = clips.filter({ Finder.slot(name, $0, note: { _ in }) != nil }), !some.isEmpty, some.count < clips.count { (who["clip"], who["except"]) = (.string(some.map(\.id).joined(separator: ", ")), nil) }
        if from == nil, when["keyframes"] == nil, to == nil && (go || more.isEmpty) || go && to.map(isNow) ?? true {
            // (As much as is usual then. A zoom is a movement that comes ready-made.)
            if when.isEmpty, more.isEmpty, to == nil { if let word { throw word.usual }; if zoom != nil { return nil } }
            // (An example that is what the clip has already would change nothing either.)
            let first = clips.lazy.compactMap { c in Finder.slot(name, c, note: { _ in }) }.first, isSo = k == "duration" ? clips.allSatisfy { abs($0.duration - 2) < f.comp.frame / 2 } : isNow(usual), some = !isSo ? usual : other ?? first?.spec.def.json ?? usual, moving = go || !sample.isEmpty
            let args = who.merging(["project": .string(try call.projectID())]) { $1 }.merging(moving ? when.merging(["property": .string(name), "to": some]) { $1 }.merging(sample) { $1 } : ["set": .object([name: some])]) { $1 }
            throw CommandError("\(what). Say \(k == "position" ? "where" : moving ? "how far it goes" : "how much"), like \(Show.call(moving ? "animate" : "set", .object(args))).")
        }
        if !left.isEmpty { note += " \(Read.list(left.map { "“\($0)”" })) \(left.count == 1 ? "was" : "were") ignored." }
        _ = call.takeRest()
        let none: [String: JSON] = ["settings": .null, "preset": .null, "mask": .null, "called": .null, "enabled": .null]
        if isRate, let from, let to { return call.handed(to: "speed_ramp", without: "effect", none.merging(["from": from, "to": to]) { $1 }, "\(what). One that changes is a ramp, so speed_ramp was used.\(note)") }
        guard go else { return call.handed(to: "set", without: "effect", none.merging(["set": .object(to.map { [name: $0].merging(more) { a, _ in a } } ?? more)]) { $1 }, "\(what), so set was used.\(note)") }
        when.merge(["property": .string(name), "from": from, "to": to].compactMapValues { $0 }) { $1 }
        let how = from == nil ? ["start", "end", "duration", "ease", "loop"].filter { when[$0] != nil }.map { "“\($0)”" } : []
        note = (how.isEmpty ? "\(what), so animate was used." : "\(what). With \(Read.list(how)) it is a movement, so animate was used.") + note
        guard !more.isEmpty, let batch = Op.find("batch") else { return call.handed(to: "animate", without: "effect", none.merging(who) { $1 }.merging(when) { $1 }, note) }
        let steps: [JSON] = [.object(who.merging(when) { $1 }.merging(["op": "animate"]) { $1 }), .object(who.merging(["op": "set", "set": .object(more)]) { $1 })]
        return Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": .array(steps)], note: note)
    }

    /// “Crop”, “flip horizontal” and “fast forward” work as commands: sent as an effect they do the same.
    private static func habit(_ w: String, _ settings: [String: JSON], _ call: Call) -> Detour? {
        var given = settings, w = w
        // “Horizontal flip”, or {"effect": "flip", "direction": "vertical"}: at a cut nothing flips that way, so it is the picture.
        let words = Set(Op.words(w)), sides = ["horizontal": "horizontal", "horizontally": "horizontal", "vertical": "vertical", "vertically": "vertical"]
        if words.subtracting(sides.keys).subtracting(["effect"]).isSubset(of: ["flip", "flipped", "mirror", "mirrored"]) {
            let n = given.keys.sorted().first { sides[Easing.key(given[$0]?.text ?? "")] != nil || sides[Easing.key($0)] != nil && given[$0]?.flag == true }
            if let side = words.compactMap({ sides[$0] }).first ?? n.flatMap({ sides[Easing.key(given[$0]?.text ?? "")] ?? sides[Easing.key($0)] }) {
                if let n { given[n] = nil; call.forget(n) }
                w = "flip \(side)"
            }
        }
        guard Habits.advice(w, instead: "effect") != nil, let h = Habits.command(w, &given), ["set", "apply_motion"].contains(h.op.name) else { return nil }
        _ = call.takeRest()
        return call.handed(to: h.op.name, without: "effect", given.merging(["settings": .null]) { $1 }, h.note.replacingOccurrences(of: "“\(w)” is called \(h.op.name) here", with: "“\(w)” is no effect, so \(h.op.name) was used"))
    }

    /// “VHS and glow” are two, where nothing is called that (“black and white” is one). A word like “dark and moody” rather means a look, unless both are names of effects.
    private static func apart(_ w: Wanted) -> [Wanted] {
        let kinds: Set<EffectDef.Kind> = [.filter, .audio]
        // “VHS with strong noise” and “glow with a radius of 20”: what comes after it is a setting of that one.
        if let r = w.name.range(of: #"\s+with\s+(an?\s+)?"#, options: [.regularExpression, .caseInsensitive]), case let name = String(w.name[..<r.lowerBound]), case let rest = String(w.name[r.upperBound...]), let d = base(name) {
            let at = rest.range(of: #"(\s+of)?\s+\d+(\.\d+)?\s*(%|px)?$"#, options: .regularExpression)
            let own = at.map { (of: String(rest[..<$0.lowerBound]), how: rest[$0].replacingOccurrences(of: "of", with: "").trimmingCharacters(in: .whitespaces)) } ?? Words.portion(rest) { _, of in d.param(of) != nil }.map { (of: $0.of, how: $0.how) }
            if let own, d.param(own.of) != nil { return [Wanted(name: name, settings: [own.of: .string(own.how)].merging(w.settings) { $1 }, preset: w.preset)] }
        }
        let all = pieces(w.name)
        func isLook(_ n: String) -> Bool { let k = Easing.key(dosed(n)?.look ?? n); return LookStore.shared.all.contains { [Easing.key($0.id), Easing.key($0.name)].contains(k) } }
        // (“More contrast and less color” are two wishes for one tool.)
        guard all.count > 1, Words.known(w.name, kinds) == nil, !isLook(w.name), EffectRegistry.shared["colorAdjust"].flatMap({ grade(w.name, $0) }) == nil else { return [w] }
        let whole = isElse(w.name) ? Words.place(w.name, except: "add_effect", onto: true)?.command ?? "set" : nil
        func isCalled(_ n: String) -> Bool { known(kinds).contains { [Easing.key($0.id), Easing.key($0.name)].contains(Easing.key(n)) } }
        // (“Warm and golden” and “vintage and faded” only say what one look is like.)
        func isMood(_ n: String) -> Bool { base(n).map { idle.contains($0.id) && Words.about(n, $0)?.value != nil } ?? (!isLook(n) && ["apply_look", "apply_stack"].contains(Words.place(n, except: "add_effect", onto: true)?.command)) }
        if all.allSatisfy(isMood), !Library.looks(fitting: w.name).isEmpty, let l = Words.anyLook(w.name) { return [Wanted(name: l.name, settings: w.settings, preset: w.preset)] }
        func isOwn(_ n: String) -> Bool { properties[Easing.key(n)] != nil || said[Easing.key(n)] != nil || Habits.advice(n, instead: "effect") != nil }
        // (“Fade in and blur” is a movement and more, “slide in with a fade” only one way to arrive. “Golden Reel and vhs” is a look and an effect.)
        let isMore = all.allSatisfy { properties[Easing.key($0)] != nil } || whole == "apply_motion" && MotionWords.meant(w.name).count < all.count && !all.allSatisfy { isElse($0) && !isOwn($0) } || whole == "apply_look" && all.contains(where: isLook)
        guard all.allSatisfy({ n in (whole == nil || isMore) && isElse(n) || base(n) != nil && (whole == nil || isMore || whole == "apply_motion" || isCalled(n)) }) else { return [w] }
        return all.map { Wanted(name: $0, settings: w.settings, preset: w.preset) }
    }

    /// What “and”, “with” and commas hold together. (“Black and white and grain” are two.)
    private static func pieces(_ name: String) -> [String] {
        let parts = name.replacingOccurrences(of: #"\s*(\+|&|\b(and|plus|with)\b)\s*"#, with: ",", options: [.regularExpression, .caseInsensitive]).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.reduce(into: []) { l, n in if let a = l.last, Words.known("\(a) and \(n)", [.filter, .audio]) != nil { l[l.count - 1] = "\(a) and \(n)" } else { l.append(n) } }
    }

    /// The effect that is meant, also in “strong vhs” and “golden glow”, which say how it should be.
    private static func base(_ n: String) -> EffectDef? { Words.known(n, [.filter, .audio]) ?? dose(n).flatMap { Words.known($0.of.name, [.filter, .audio]) } }

    /// “Strong vhs”, “glow 50%”, “golden glow”, “opacity 50%” and “Golden Reel 50%”: what it is, and the word that says how it should be.
    private static func dose(_ n: String) -> (of: Wanted, word: String)? {
        let kinds: Set<EffectDef.Kind> = [.filter, .audio], x = written(n)
        guard Words.known(n, kinds) == nil else { return nil }
        if x.name != n, let v = x.settings.first?.value.text ?? x.preset { return (x, v) }
        if let r = Words.ready(n, kinds) { return (Wanted(name: r.def.id, preset: r.preset), r.preset) }
        if let p = Words.portion(n, kinds) { return (Wanted(name: p.of, preset: Read.degree(p.how)?.times == 1 ? nil : p.how), p.how) }
        guard let p = dosed(n), Words.known(p.look, kinds) == nil else { return nil }
        if p.strength.contains("%"), properties[Easing.key(p.look)] != nil { return (Wanted(name: p.look, settings: ["amount": .string(p.strength)]), p.strength) }
        return Words.look(p.look) == nil ? nil : (Wanted(name: p.look, settings: ["strength": .string(p.strength)]), p.strength)
    }

    /// Several in one call: whether a setting is for this one. What is called like one of them is for that one, times are for a movement, and "noise" is for the effect that has it. How much of it and a color are for each of them.
    private static func isFor(_ key: String, _ name: String, of names: [String]) -> Bool {
        let n = String(key.prefix { $0 != "." }), k = Easing.key(n), kinds: Set<EffectDef.Kind> = [.filter, .audio]
        func title(_ n: String) -> String { let k = Easing.key(n); return proper[k] ?? said[k]?.name ?? k }
        func has(_ w: String) -> Bool { !isElse(w) && Words.known(w, kinds)?.param(n) != nil }
        func isSame(_ a: String, _ b: String) -> Bool { a == b || Words.known(a, kinds).map { $0.id == Words.known(b, kinds)?.id } ?? false }
        // (“Brightness, contrast” are one effect, which gets both.)
        let own = names.filter { title($0) == title(n) || !names.contains(where: has) && isSame($0, n) }
        if !own.isEmpty { return own.contains { isSame($0, name) } }
        // (A look and a generator are there for a time as an effect is.)
        func moves(_ n: String) -> Bool { isElse(n) && !["apply_look", "add_generator"].contains(Words.place(n, except: "add_effect", onto: true)?.command ?? "") }
        if times[k] != nil, names.contains(where: moves) { return moves(name) || has(name) }
        return has(name) || !names.contains(where: has) || ["amount", "strength", "intensity"].contains(k) || (isElse(name) ? k == "direction" : ["mix", "opacity", "color", "colour"].contains(k))
    }

    /// Whether a name stands for something that is no effect: what every clip has, a movement, a transition.
    private static func isElse(_ n: String) -> Bool {
        let k = Easing.key(n)
        if said[k] != nil { return true }
        if Words.known(n, [.filter, .audio]) != nil { return false }
        if properties[k] != nil || Habits.advice(n, instead: "effect") != nil { return true }
        if let p = dosed(n), p.strength.contains("%"), properties[Easing.key(p.look)] != nil { return true }
        guard let p = Words.place(n, except: "add_effect", onto: true) else { return false }
        return p.sure || (try? def(n, [.filter, .audio], "effect", note: { _ in })) == nil
    }

    /// "effect": "all", "settings": {"fadeOut": 0.5} for clips without effects: no effect is named, and it is the clip that has these.
    private static func own(_ name: String?, _ settings: [String: JSON], _ call: Call) throws -> Detour? {
        var p = try call.project()
        let f = try call.finder(p), clips = try f.editable(), k = Easing.key(name ?? ""), s = Setter(call: call, comp: f.comp.id)
        let effects = clips.flatMap(\.effects)
        guard ["", "all", "any", "none", "clip", "clips", "everything", "effect", "effects"].contains(k) || Finder.isKind(k), !k.isEmpty || effects.isEmpty,
              !effects.contains(where: { e in settings.keys.contains { EffectRegistry.shared[e.type]?.param($0) != nil } }) else { return nil }
        // (Tried on a copy: whatever set takes for one of them is a property.)
        for (n, v) in settings { guard clips.contains(where: { k in do { _ = try s.set(k.id, n, v, in: &p); return true } catch { return false } }) else { return nil } }
        let names = settings.keys.sorted()
        return call.handed(to: "set", without: "effect", ["settings": .null, "set": .object(settings)], "\(Read.list(names.map { "“\($0)”" })) \(names.count == 1 ? "belongs" : "belong") to the clip and to no effect, so set was used.")
    }

    /// Exposure, contrast and the like are no settings of the effect that a look is, but apply_look changes them in it.
    private static func graded(_ name: String?, _ settings: [String: JSON], _ call: Call) throws -> Detour? {
        let op = Op.find("apply_look"), values = settings.keys.sorted().filter { n in op?.arg(n).map { amounts.contains($0.name) } ?? false }
        guard !values.isEmpty, !call.has("at"), case let on = try call.finder(call.project()).editable().map({ k in name.map { Finder.effect($0, k) } ?? k.effects.last }), on.allSatisfy({ $0?.type == ChimeraFX.effect }) else { return nil }
        // (One in a mask is named, or apply_look would take the one for the whole picture.)
        let inside = on.compactMap { $0 }.filter { $0.mask != nil }.map(\.id)
        return call.handed(to: "apply_look", without: "effect", ["settings": .object(settings), "lookEffect": inside.isEmpty ? .null : .list(inside)], "\(Read.list(values.map { "“\($0)”" })) \(values.count == 1 ? "is" : "are") set with apply_look, so that was used.")
    }

    /// A generator over clips, for as long as they last.
    private static func over(_ on: [Clip], _ f: Finder, _ g: Words.Place, _ w: Wanted, _ settings: [String: JSON], _ preset: String?, _ call: Call) throws -> Detour {
        let start = on.map(\.start).min() ?? 0, stop = on.map(\.end).max() ?? start, group = f.comp.id == f.project.main ? nil : f.comp
        var (a, b, settings) = (start, stop, w.settings.merging(settings) { x, _ in x })
        // Or when it was to be there. (Several clips have only the time of the video in common.)
        if var k = on.first, case let own = when(settings, Words.known(g.said, [.generator]).map { [$0] } ?? [], k, f), !own.isEmpty {
            for n in own.keys { settings[n] = nil }
            if on.count > 1 { (k.start, k.duration) = (0, f.comp.duration) }
            let s = try stretch(own, of: k, f, call)
            (a, b) = (k.start + s.from, k.start + s.to)
        }
        var args: [String: JSON] = ["generator": .string(g.said), "settings": .object(settings), "at": .number(a), "duration": .number(b - a), "lane": .num((on.map(\.lane).max() ?? 0) + 1), "comp": .str(group?.id)]
        args["project"] = (try? call.projectID()).map { .string($0) }
        args["preset"] = .str(w.preset ?? preset)
        return Detour(op: Op.find("add_generator") ?? call.op, args: args, note: "“\(g.name)” is a generator: it makes a picture of its own, so it is a clip \(a < stop && b > start ? "that lies over \(Finder.some(on, 4))" : "of its own")\(group.map { " in the group “\($0.name)”" } ?? "").")
    }

    /// The call for the command that puts such a thing in place, with all that was said beside its name.
    private static func handed(over to: Words.Place, _ settings: [String: JSON], _ preset: String?, _ call: Call) -> Detour? {
        if settings.isEmpty { call.forget("settings") } else { call.put(.object(settings), as: "settings") }
        if let preset, to.command == "apply_look", isShare(preset) { call.forget("preset"); call.put(.string(preset), as: "strength") } else if let preset { call.put(.string(preset), as: "preset") }
        return call.detour("effect", to)
    }

    /// The one at the start or the end of a clip. (The other clip at the cut can hold it, too.)
    private static func transition(_ k: Clip, start: Bool, _ c: Comp) -> Transition? {
        (start ? k.transitionIn : k.transitionOut) ?? Timeline.neighbor(k, after: !start, in: c).flatMap { start ? $0.transitionOut : $0.transitionIn }
    }

    /// {"effect": "wipe"} where the cut has a wipe: what was said changes that one, and the rest of it stays. Nil when none is there.
    private static func changed(_ d: EffectDef, _ clips: [Clip], _ settings: [String: JSON], _ preset: String?, _ call: Call) throws -> Detour? {
        guard let op = Op.find("add_transition"), case let c = try call.finder(call.project()).comp else { return nil }
        var steps: [[String: JSON]] = [], notes = ["“\(d.name)” is a transition, so \(op.name) was used."]
        for k in clips {
            guard let start = [true, false].first(where: { transition(k, start: $0, c)?.type == d.id }), let t = transition(k, start: start, c), !steps.contains(where: { $0["clip"]?.text == Timeline.neighbor(k, after: false, in: c)?.id && $0["side"] == "end" && start }) else { continue }
            var step: [String: JSON] = ["op": .string(op.name), "clip": .string(k.id), "side": start ? "start" : "end", "transition": .string(d.id), "duration": .number(t.duration), "ease": .string(t.ease), "align": .string(t.align.rawValue)], new = settings, word = preset
            for n in settings.keys { if d.param(n) == nil, let a = op.args.first(where: { $0.answers(to: Easing.key(n)) }) { step[a.name] = new.removeValue(forKey: n) } }
            if let w = word, let m = meant(w, d, new, now: t.params, on: .string(k.id), call) { notes.append(m.said); word = m.preset; new.merge(m.settings) { a, _ in a } }
            if let n = word {
                guard called(n, d) != nil || plain.contains(Easing.key(n)) else { throw CommandError("Nothing was changed: “\(d.name)” has no preset “\(n)”. Presets: \(d.presets.map(\.name).joined(separator: ", ")).") }
                step["preset"] = .string(n)
            } else {
                var now = t.params.mapValues(\.value.json)
                for f in Settings.read(new, d, note: { notes.append($0) }) { now[f.spec.id] = try Read.value(f.value, f.spec, old: t.params[f.spec.id]?.value ?? f.spec.def, name: "\(d.id).\(f.spec.id)", Read.Scene(frame: c.size, rate: c.rate), note: { notes.append($0) }).json }
                new = now
            }
            step["settings"] = new.isEmpty ? nil : .object(new)
            steps.append(step)
        }
        let note = notes.filter { !$0.isEmpty }.reduce(into: []) { l, n in if !l.contains(n) { l.append(n) } }.joined(separator: " ")
        guard steps.count > 1, let batch = Op.find("batch") else { return steps.first.map { Detour(op: op, args: $0.filter { $0.key != "op" }.merging(["project": .str(call.found)]) { $1 }, note: note) } }
        return Detour(op: batch, args: ["project": .str(call.found), "ops": .array(steps.map(JSON.object))], note: note)
    }

    /// "e5", "e5, e6", ["e5", "e6"]: effects by their ids, and nothing else.
    static func ids(_ j: JSON?) -> [ID]? {
        guard let l = j.map(Call.unpacked)?.strings, !l.isEmpty, l.allSatisfy({ $0.range(of: #"^[eE]\d+$"#, options: .regularExpression) != nil }) else { return nil }
        return l.map { $0.lowercased() }
    }

    /// Where the name of an effect stands when it isn't under “effect”.
    static let namers: Set<String> = ["effect", "effectname", "effectid", "type", "name", "filter", "filtername", "fx", "look", "motion", "generator", "transition"]

    /// {"setting": "noise", "value": 85} says what {"noise": 85} does, beside the effect or among its settings.
    static func named(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        let effect = given["effect"]?.text ?? "", names: Set = ["setting", "settingname", "property", "propertyname", "prop", "param", "paramname", "parameter", "parametername", "attribute", "key", "field"]
        func read(_ o: inout [String: JSON], _ names: Set<String>) {
            func find(_ l: Set<String>) -> String? { o.keys.sorted().first { l.contains(Easing.key($0)) } }
            // (The “key” of a green screen is a color.)
            guard let n = find(names), let name = o[n]?.text, Read.number(.string(name)) == nil, !Settings.isColor(.string(name)), let v = find(["value", "newvalue", "settingvalue", "to"]) else { return }
            let isEffect = Easing.key(name) == Easing.key(effect)
            // (A “name” can be one that it is to get.)
            if Easing.key(n) == "name", !isEffect, let d = Words.known(effect, [.filter, .audio]), Settings.named(name, nil, d) == nil { return }
            o[n] = nil
            // {"setting": "noise", "from": 0, "to": 85} lets it move.
            if let from = find(["from"]).flatMap({ o.removeValue(forKey: $0) }) { o[isEffect ? "amount" : name] = ["from": from, "to": o.removeValue(forKey: v) ?? .null] } else if !isEffect { o[name] = o.removeValue(forKey: v) }
        }
        read(&rest, names)
        guard var s = given["settings"].map(Call.unpacked)?.object else { return }
        read(&s, effect.isEmpty ? names : names.union(["name"]))
        given["settings"] = .object(s)
    }

    /// {"effect": "e5"} says which clip it is on.
    static func clip(of given: inout [String: JSON]) { if given["clip"] == nil, ids(given["effect"]) != nil { given["clip"] = given["effect"] } }

    /// An effect named by its id is the one that is meant, wherever the id stands: {"clip": "e5"}, {"clip": "c2", "id": "e5"}. The call names it and its
    /// clip then, and nothing else is touched. What says two things is refused, with a call for each.
    private static func byID(_ call: Call, _ arg: String = "effect", of whose: String = "clip", with more: [String: JSON] = [:]) throws {
        let name = call[arg], said = ids(name), clip = ids(call[whose]), rest = call.takeRest { ids(call.rest[$0]) != nil }.flatMap { ids($0.value) ?? [] }, beside = (rest.isEmpty ? clip ?? [] : rest).filter { !(said ?? []).contains($0) }
        guard said != nil || !beside.isEmpty else { return }
        let p = try call.project(), f = try call.finder(p)
        func spot(_ id: ID) -> (comp: Comp, clip: Clip, effect: Effect)? { ([f.comp] + p.comps).lazy.compactMap { c in c.clips.lazy.compactMap { k in k.effects.first { $0.id == id }.map { (c, k, $0) } }.first }.first }
        func title(_ e: Effect) -> String { EffectRegistry.shared[e.type]?.name ?? e.type }
        func way(_ k: Clip, _ e: Effect) -> String { "For \(title(e)) (\(e.id)): \(call.again(more.merging([whose: .string(k.id), arg: .string(e.id)]) { $1 }))." }
        // "effect": "vhs", "id": "e5" is one and the same.
        func isSame(_ id: ID) -> Bool { spot(id).map { s in var k = s.clip; k.effects = [s.effect]; return Finder.effect(name?.text ?? "", k) != nil } ?? false }
        let meant = said ?? (name == nil ? beside : beside.filter(isSame)), spots = meant.compactMap(spot)
        let on = clip == nil ? call[whose].flatMap { try? f.clips($0) } : nil
        if name != nil, let s = beside.lazy.compactMap(spot).first(where: { !meant.contains($0.effect.id) }) {
            let k = on?.first ?? s.clip, other = spots.first?.effect ?? name?.text.flatMap { Finder.effect($0, k) }
            throw CommandError("\(s.effect.id) is \(title(s.effect)) on \(s.clip.label), and “\(arg)” says \(Read.quoted(name ?? .null)). \(way(s.clip, s.effect))\(other.map { " " + way(spots.first?.clip ?? k, $0) } ?? (Easing.key(name?.text ?? "") == "all" ? " For all: \(call.again(more.merging([whose: .string(k.id)]) { $1 }))." : ""))")
        }
        guard !spots.isEmpty else { if name == nil { call.put(.string(meant.joined(separator: ", ")), as: arg) }; return }
        if let on, let s = spots.first(where: { s in !on.contains { $0.id == s.clip.id } }) {
            let k = on.count == 1 ? on[0] : nil, other = k.flatMap { k in Finder.effect(s.effect.type, k) ?? (k.effects.count == 1 ? k.effects[0] : nil) }
            throw CommandError("\(s.effect.id) is \(title(s.effect)) on \(s.clip.label), not on \(Finder.some(on, 4)). \(way(s.clip, s.effect))\(k.flatMap { k in other.map { " On \(k.label) is \(title($0)). " + way(k, $0) } } ?? "")")
        }
        call.put(.string(meant.joined(separator: ", ")), as: arg)
        guard clip != nil || name == nil else { return }
        if clip != nil {
            call.put(.string(each(spots.map { ($0.clip, $0.effect.id) }).map(\.id).joined(separator: ", ")), as: whose)
            if let c = spots.first?.comp, c.id != f.comp.id { call.put(.string(c.id), as: "comp") }
        }
        if name == nil { call.warn("\(Read.list(spots.map { "\($0.effect.id) is \(title($0.effect)) on \($0.clip.label)" })), so \(spots.count == 1 ? "that effect was" : "those effects were") taken.") }
    }

    /// "vhs.mix", "e5.mix" and {"vhs": {"mix": 85}}: the effect stands in front of its setting. The settings by what stands there; those without it are at "".
    /// - Parameter own: The effects that are named already: a setting that one of them has under such a name is no effect.
    static func heads(_ settings: [String: JSON], own: [EffectDef]? = nil, on clips: [Clip] = []) -> [String: [String: JSON]] {
        let all = clips.flatMap { k in k.effects.map { (k, $0) } }, isOpen = own == nil, own = own ?? all.compactMap { EffectRegistry.shared[$0.1.type] }
        func isEffect(_ s: String, dotted: Bool = false) -> Bool {
            let k = Easing.key(s)
            func isCalled(_ d: EffectDef) -> Bool { Easing.key(d.id) == k || Easing.key(d.name) == k }
            guard !k.isEmpty, dotted || !own.contains(where: { $0.param(s) != nil }) else { return false }
            return all.contains { k0, e in e.id == s.lowercased() || Easing.key(k0.called(e)) == k || EffectRegistry.shared[e.type].map(isCalled) ?? false } || known([.filter, .audio]).contains(where: isCalled)
                // (Where no effect is named, "sepia.mix" is about that one, unless one that is there has something called so.)
                || dotted && isOpen && Words.known(s, [.filter, .audio]) != nil && !own.contains { Settings.named(s, nil, $0) != nil }
        }
        var out: [String: [String: JSON]] = [:]
        for (n, v) in settings {
            if let o = v.object, isEffect(n) { out[n, default: [:]].merge(o) { a, _ in a } }
            else if let i = n.firstIndex(of: "."), case let h = String(n[..<i]), isEffect(h, dotted: true) { out[h, default: [:]][String(n[n.index(after: i)...])] = v }
            // {"glow": 60} is how much of it, where that is the effect. (The “delay” of an echo is its time.)
            else if v.object == nil, v.flag == nil, !own.contains(where: { $0.param(n) != nil }), let d = Words.known(n, [.filter, .audio]), own.contains(where: { $0.id == d.id }), let s = Settings.whole(d), Settings.named("amount", v, d)?.id == s.id, Settings.named(n, v, d).map({ $0.id == s.id }) ?? true { out[n, default: [:]][s.id] = v }
            else { out["", default: [:]][n] = v }
        }
        return out
    }

    /// What `heads` parted, for one effect. In {"vhs": 80, "wear": 20} the wear is given twice: its own name counts.
    private static func merged(_ list: [String: [String: JSON]]) -> (all: [String: JSON], note: String) {
        list.sorted { $0.key < $1.key }.flatMap(\.value).reduce(into: (all: [:], note: "")) { r, x in
            if let a = r.all[x.key], a != x.value { r.note += " “\(x.key)” was given twice, so \(a.string()) was taken and \(x.value.string()) was left out." } else { r.all[x.key] = x.value }
        }
    }

    /// Without a name the last effect is meant, unless what was given is only for another one.
    private static func fitting(_ settings: [String: JSON], _ preset: String?, _ k: Clip, _ call: Call) throws -> Effect {
        let last = try one(nil, k)
        guard k.effects.count > 1, !settings.isEmpty || preset != nil else { return last }
        func has(_ e: Effect, _ n: String, _ exact: Bool) -> Bool {
            guard let d = EffectRegistry.shared[e.type] else { return false }
            return Finder.pick(n, d.allParams) != nil || ["x", "y"].contains(Easing.key(n)) && Finder.place(d) != nil || !exact && Settings.named(n, settings[n], d) != nil
        }
        func isPreset(_ e: Effect) -> Bool { EffectRegistry.shared[e.type]?.presets.contains { Easing.key($0.name) == Easing.key(preset ?? "") } ?? false }
        let names = settings.keys.sorted(), all = names.count + (preset == nil ? 0 : 1)
        // All of it by its own names, then by those that other programs have for it, then some of it.
        for (least, exact) in [(all, true), (all, false), (1, true)] {
            let fit = k.effects.filter { e in names.filter { has(e, $0, exact) }.count + (preset != nil && (!exact || isPreset(e)) ? 1 : 0) >= least }
            if fit.contains(last) { return last }
            guard let e = fit.first else { continue }
            let own = names.filter { has(e, $0, exact) }, what = own.isEmpty ? "“\(preset ?? "")” is a preset" : "\(Read.list(own.map { "“\($0)”" })) \(own.count == 1 ? "is a setting" : "are settings")"
            if fit.count == 1 { call.warn("\(what) of \(k.called(e)) (\(e.id)), so that effect was taken."); return e }
            throw CommandError("\(what) of \(Read.count(fit.count, "effect")) on \(k.label). \(fit.map { "For \(k.called($0)) (\($0.id)): \(call.again(["clip": .string(k.id), "effect": .string($0.id)].merging(settings.isEmpty ? [:] : ["settings": .object(settings)]) { $1 }))." }.joined(separator: " "))")
        }
        return last
    }

    /// A mask cuts its clip, until an effect takes it.
    private static func tellTaken(_ m: ID, by name: String, _ k: Clip, _ call: Call) {
        guard let x = k.masks.first(where: { $0.id == m }), x.enabled, !k.effects.contains(where: { $0.mask == m }) else { return }
        call.warn("Until now \(m) cut \(k.label). Now it only says where \(name) is, and all of \(k.id) is seen again. If \(k.id) is to be cut as well, give it a second mask with add_mask.")
    }

    /// The effect of a clip that is meant; the last one when nothing is said.
    private static func one(_ name: String?, _ k: Clip) throws -> Effect {
        guard let last = k.effects.last else { throw CommandError("\(k.label) has no effects. Add one with add_effect.") }
        guard let name else { return last }
        if let e = Finder.effect(name, k) { return e }
        throw CommandError("\(k.label) has no effect “\(name)”. It has: \(k.effects.map { Show.effect($0, k) }.joined(separator: ", ")).")
    }

    /// Each setting with the effect that it is for: of several of a kind the one in which it is set, unless the name is that of just one.
    private static func holders(_ e: Effect, _ name: String?, _ settings: [String: JSON], _ k: Clip) -> [(effect: Effect, settings: [String: JSON])] {
        guard let d = EffectRegistry.shared[e.type], k.effects.filter({ $0.type == e.type }).count > 1, name.map({ Finder.isKind($0, e, k) }) ?? true else { return [(e, settings)] }
        var each: [ID: [String: JSON]] = [:]
        for (n, v) in settings { each[Settings.named(n, v, d).flatMap { Finder.holder($0.id, d.id, k, named: e)?.id } ?? e.id, default: [:]][n] = v }
        return k.effects.compactMap { x in each[x.id].map { (x, $0) } }
    }

    /// {"noise": {"from": 0, "to": 85, "duration": 2}} lets a setting move: animate does that, once the effect is there with the others.
    private static func moved(_ d: EffectDef, as head: String, named name: String?, _ settings: [String: JSON], _ preset: String?, on clips: [Clip] = [], _ call: Call) -> Detour? {
        let about = name.flatMap { Words.about($0, d) }
        func moving(_ n: String, _ v: JSON) -> String? { (Finder.pick(n, d.allParams) ?? Settings.named(n, v, d, about: about?.setting)).flatMap { [.number, .angle, .point, .color].contains($0.kind) ? $0.id : nil } }
        var moves: [String: JSON] = [:], settings = settings, said: [String] = []
        // (Both ends as this setting counts: a brightness of 50 is one stop.)
        func put(_ s: String, _ n: String, _ v: JSON) {
            moves[s] = .object((v.object ?? [:]).sorted { $0.key < $1.key }.reduce(into: [:]) { o, x in
                var one = [n: x.value]
                if ["from", "to", "start", "end"].contains(Easing.key(x.key)), Read.number(x.value) != nil { turn(&one, about, d, is: call.op.name == "set_effect"); one[n] = Finder.setting(n, one[n] ?? x.value, d, about: about?.setting, note: { if !said.contains($0) { said.append($0) } })?.value }
                o[x.key] = one[n] ?? x.value
            })
        }
        for (n, v) in settings where v.object != nil { if v.field("from", "to", "start", "end", "keyframes") != nil, let s = moving(n, v.field("to", "end") ?? .number(1)) { put(s, n, v); settings[n] = nil } }
        // {"from": 0, "to": 40} alone is about how much of it.
        if moves.isEmpty, d.param("from") == nil, let to = settings["to"], let from = settings["from"], let s = moving("amount", to) { put(s, "amount", ["from": from, "to": to]); (settings["from"], settings["to"]) = (nil, nil) }
        guard !moves.isEmpty, let animate = Op.find("animate"), let batch = Op.find("batch"), let project = try? call.projectID() else { return nil }
        let times = settings.filter { ["duration", "start", "end", "ease", "easing"].contains(Easing.key($0.key)) && d.param($0.key) == nil }, left = settings.filter { times[$0.key] == nil }
        let who = Dictionary(call.asked.compactMap { k, v in ["clip": "clip", "except": "except", "comp": "comp", "at": "start"][k].map { ($0, v) } }) { a, _ in a }, called = call.op.name == "add_effect" ? call["called"]?.text : nil, isPlain = preset == nil && !call.has("mask") && (called != nil || !call.has("called"))
        // (Sent once more it is the same movement, and no second effect on top.)
        let there = !isPlain ? [] : clips.compactMap { k in k.effects.last { $0.type == d.id && $0.name.map(Easing.key) == called.map(Easing.key) }.flatMap { e in e.enabled && (left.isEmpty && e.params.isEmpty || moves.keys.allSatisfy { !(e.params[$0]?.keys.isEmpty ?? true) }) ? "\(k.label) has \(d.name) (\(e.id))" : nil } }
        let isThere = !there.isEmpty && there.count == clips.count
        // (By a name that another one has already it can't be found.)
        if let called, !isThere, clips.contains(where: { Finder.effect(called, $0) != nil }) { return nil }
        let note = isThere ? "\(Read.list(there)) already, so \(there.count == 1 ? "that one was" : "those were") used.\(called == nil ? " For a second one on top of it give that a name, with “called”." : "")" : "A setting that goes from one value to another moves, so animate was used.\(said.map { " \($0)" }.joined())"
        let way = times.merging(who) { $1 }.merging(["property": .object(Dictionary(uniqueKeysWithValues: moves.map { ("\(called ?? head).\($0.key)", $0.value) }))]) { $1 }
        if isThere || call.op.name == "set_effect", isPlain, left.isEmpty, !call.has("enabled") { return Detour(op: animate, args: way.merging(["project": .string(project)]) { $1 }, note: note) }
        let first = call.asked.merging(["op": .string(isThere ? "set_effect" : call.op.name), "settings": .object(left), "preset": .str(preset)]) { $1 }
        return Detour(op: batch, args: ["project": .string(project), "ops": [.object(first), .object(way.merging(["op": "animate"]) { $1 })]], note: note)
    }

    /// “VHS and glow” are two, where both are there and nothing is called that.
    private static func several(_ name: String, on clips: [Clip]) -> [String] {
        func isThere(_ n: String) -> Bool { has(n, clips) }
        var left = isThere(name) ? [] : words(name).replacingOccurrences(of: #"\s*(\+|&|\band\b)\s*"#, with: ",", options: [.regularExpression, .caseInsensitive]).split(separator: ",").map(String.init), all: [String] = []
        // (“Black and white” is one of them.)
        while let n = (0..<left.count).last(where: { isThere(left[...$0].joined(separator: " and ")) }) {
            let one = left[...n].joined(separator: " and ")
            if !all.contains(one) { all.append(one) }
            left.removeFirst(n + 1)
        }
        return left.isEmpty && !all.isEmpty && Set(all.flatMap { n in clips.compactMap { Finder.effect(n, $0)?.id } }).count >= all.count ? all : [name]
    }

    /// Whether one of these clips has it. (A look is found by some of its words too, and “Golden Reel and vhs” is more than that look.)
    private static func has(_ n: String, _ clips: [Clip]) -> Bool {
        clips.contains { k in Finder.effect(n, k).map { e in Show.look(e).map { Easing.key($0) == Easing.key(n) } ?? true || apart(Wanted(name: n)).count == 1 } ?? false }
    }

    /// Another look is on these clips than the one that was named. Which one, and the ways to go on: `way` gets the clips and the effect.
    private static func otherLook(_ name: String, _ clips: [Clip], _ way: (_ clip: JSON, _ effect: JSON, _ look: String) -> String) -> CommandError? {
        let on = clips.compactMap { k in k.effects.last { $0.type == ChimeraFX.effect }.map { (clip: k, effect: $0) } }
        guard let one = on.first, let l = Words.lookCalled(name) else { return nil }
        let there = on.prefix(4).map { "\($0.clip.label) has the look “\(Show.look($0.effect) ?? "?")” (\($0.effect.id))" }
        return CommandError("\(Read.list(there)), not “\(l.name)”. \(way(.string(on.map(\.clip.id).joined(separator: ", ")), .string(on.count == 1 ? one.effect.id : ChimeraFX.effect), l.name))")
    }

    static func set(_ call: Call) throws -> CommandResult {
        let mask = try call.text("mask"), called = try call.text("called")
        var presetName = try call.text("preset"), settings = try call.settings()
        try byID(call, with: settings.isEmpty ? [:] : ["settings": .object(settings)])
        for r in call.takeRest() { settings[r.name] = r.value }
        // (“None” beside something to change is no preset, and no wish to have all of it back as it came.)
        if Easing.key(presetName ?? "") == "none", !settings.isEmpty || call.has("enabled") || mask != nil || called != nil { presetName = nil }
        let clips = try call.finder(call.project()).editable()
        // "enabled": "toggle", for “toggle_effect”
        let flips = Easing.key(call["enabled"]?.text ?? "") == "toggle", isShut = try !flips && call.flag("enabled") == false
        try notNone((try? call.names("effect")) ?? [], call)
        // Several at once, each for itself. What stands beside the effect is about the one that is named there.
        func apart(_ list: [(effect: String?, settings: [String: JSON])], named: String? = nil, _ note: String) -> Detour? {
            let steps: [JSON] = list.map { x in
                var a = call.asked
                (a["op"], a["effect"], a["settings"]) = ("set_effect", x.effect.map(JSON.string), x.settings.isEmpty ? nil : .object(x.settings))
                if let named, x.effect != named { for n in ["preset", "mask", "called", "enabled"] { a[n] = nil } }
                if Effects.ids(a["effect"]) != nil { a["clip"] = a["effect"] }
                return .object(a)
            }
            return Op.find("batch").map { Detour(op: $0, args: ["project": .str(call.found), "ops": .array(steps)], note: note) }
        }
        func there(_ n: String, _ k: Clip) -> Effect? { Finder.effect(n, k) ?? base(n).flatMap { Finder.effect($0.id, k) } }
        func isThere(_ n: String) -> Bool { has(n, clips) || clips.contains { Finder.effect(n, $0) == nil && there(n, $0) != nil } }
        if let l = call["effect"].map(Call.unpacked), case let all = l.array?.compactMap(\.text) ?? (l.strings ?? []).flatMap({ several($0, on: clips) }).flatMap({ n in isThere(n) ? [n] : Effects.apart(Wanted(name: n)).map(\.name) }), all.count > 1, l.array != nil || !isThere(call["effect"]?.text ?? "") {
            let some = all.contains(where: isThere), isOff = isShut
            // (What is to go off has to be there. With settings it would be added.)
            if isOff, some || l.array != nil, let none = all.first(where: { !isThere($0) }) {
                if clips.count == 1 { _ = try one(none, clips[0]) }
                throw CommandError("None of these clips has an effect “\(none)”: \(Finder.some(clips)).")
            }
            let new = all.filter { !isElse($0) }.map { n in base(n).map { ((try? def(n, [.filter, .audio], "effect", over: clips.first { $0.kind.isVisual } ?? clips.first)) ?? $0).name } }
            if !some, !isOff, !new.isEmpty, !new.contains(nil),
               let x = call.handed(to: "add_effect", without: "settings", (["effect": .array(all.map(JSON.string)), "settings": settings.isEmpty ? nil : .object(settings)] as [String: JSON?]).compactMapValues { $0 }, "\(Finder.some(clips, 4)) had no \(Read.list(new.compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, "or")) yet, so add_effect was used.") { throw x }
            let types = all.map { n in clips.lazy.compactMap { there(n, $0)?.type }.first ?? base(n)?.id ?? n }
            if some || l.array != nil || new.isEmpty, let d = apart(zip(all, types).map { n, t in (n, settings.filter { isFor($0.key, t, of: types) }) }, "Each of these effects was set by itself.") { throw d }
        }
        // [{"effect": "vhs", "settings": {"noise": 80}}], as add_effect takes them.
        let few = call["effect"].map(Call.unpacked)?.array, given = call["effect"].map(Call.unpacked)?.object != nil || few?.contains { $0.object != nil } ?? false ? try wanted(call) : []
        let each = given.map { w in (w.name, w.settings.merging(w.preset.map { ["preset": .string($0)] } ?? [:]) { a, _ in a }.merging(settings) { a, _ in a }) }
        if each.count > 1, let d = apart(each, "Each of these effects was set by itself.") { throw d }
        var name = few?.count == 1 && each.isEmpty ? few?[0].text : try each.first?.0 ?? call.text("effect")
        if let e = each.first { settings = e.1 }
        // "look": "vhs" and "settings": {"effect": "vhs"} name it as well, where nothing on the clip has such a setting.
        if name == nil, let n = settings.keys.sorted().first(where: { n in (namers.contains(Easing.key(n)) && settings[n]?.text != nil || Effects.ids(settings[n]) != nil) && !clips.contains { $0.effects.contains { EffectRegistry.shared[$0.type]?.param(n) != nil } } }) { name = settings.removeValue(forKey: n)?.text }
        // "effect": "vhs.mix", "value": 85
        if let n = name, let i = n.firstIndex(of: "."), case let h = String(n[..<i]), clips.contains(where: { Finder.effect(n, $0) == nil && Finder.effect(h, $0) != nil }), settings.count == 1, let v = settings.first, ["value", "amount", "to"].contains(Easing.key(v.key)) { (name, settings) = (h, [String(n[n.index(after: i)...]): v.value]) }
        // “Warmer” and “more contrast and less color” are what the tool for colors is to do, from where it is.
        if let n = name, settings.isEmpty, presetName == nil, !call.has("enabled"), let d = EffectRegistry.shared["colorAdjust"], let v = values(in: n), let g = grade(n, d),
           clips.allSatisfy({ Finder.effect(n, $0).map { $0.type == d.id && Easing.key($0.name ?? "") != Easing.key(n) } ?? true }) {
            (name, settings) = (d.id, g.reduce(into: [:]) { $0[$1.key] = v.whole.contains($1.key) ? .number($1.value) : more(.number($1.value)) })
        }
        // “VHS with strong noise” and “vhs(noise=80)” name a setting too, and “warm and golden” is one look.
        if let n = name, clips.allSatisfy({ Finder.effect(n, $0) == nil }), case let w = Effects.apart(n.contains { "(=".contains($0) } ? written(n) : Wanted(name: n)), w.count == 1, w[0].name != n {
            let ready = w[0].preset, isSaid = !settings.isEmpty || presetName != nil || ["enabled", "mask", "called"].contains(where: call.has)
            (name, settings) = (w[0].name, w[0].settings.merging(settings) { $1 })
            // (Of one that is there the call says something else already.)
            if let ready { if isSaid, presetName != nil || clips.contains(where: { Finder.effect(w[0].name, $0) != nil }) { call.warn("“\(ready)” in “\(n)” was left out, because the call already says what to change.") } else { presetName = ready } }
        }
        // “Strong vhs”, “glow 50%” and “golden glow” say how it should be. Where the call says something else of it, that is only what it is called.
        if let n = name, let x = dose(n), clips.allSatisfy({ Finder.effect(n, $0).map { Show.look($0) != nil && Easing.key($0.name ?? "") != Easing.key(n) } ?? true }) {
            let there = clips.compactMap { Finder.effect(x.of.name, $0) }, isPreset = Words.ready(n, [.filter, .audio]) != nil
            let isSaid = !settings.isEmpty || presetName != nil || ["enabled", "mask", "called"].contains(where: call.has)
            // (Settings that somebody made don't give way to a preset for a word, and another glow than the golden one may be meant.)
            if there.isEmpty ? Words.known(x.of.name, [.filter, .audio]) == nil : !isSaid && (!isPreset || there.allSatisfy { e in EffectRegistry.shared[e.type].map { isAsItCame(e, $0) } ?? false }) {
                (name, presetName, settings) = (x.of.name, presetName ?? x.of.preset, x.of.settings.merging(settings) { $1 })
            } else if !there.isEmpty, !isPreset {
                name = x.of.name
                call.warn("“\(x.word)” in “\(n)” was left out, because the call already says what to change.")
            }
        }
        let named = name.map { n in clips.compactMap { Finder.effect(n, $0).flatMap { EffectRegistry.shared[$0.type] } } + [Words.known(n, [.filter, .audio])].compactMap { $0 } }
        let sorted = heads(settings, own: named, on: clips), heads = sorted.keys.filter { !$0.isEmpty }.sorted()
        if !heads.isEmpty {
            func isSame(_ a: String, _ b: String) -> Bool { clips.contains { k in Finder.effect(a, k).map { $0.id == Finder.effect(b, k)?.id } ?? false } || Easing.key(a) == Easing.key(b) }
            let (bare, twice) = merged(sorted)
            // (Where no effect is named, "noise" beside "grain.amount" is for the one that has it.)
            func has(_ e: Effect, _ n: String) -> Bool { EffectRegistry.shared[e.type]?.param(n) != nil }
            let isMore = name == nil && (sorted[""] ?? [:]).keys.contains { n in clips.contains { k in k.effects.contains { has($0, n) } && !(Finder.effect(heads[0], k).map { has($0, n) } ?? true) } }
            if !isMore, (heads + [name].compactMap { $0 }).allSatisfy({ isSame($0, heads[0]) }) { (name, settings) = (name ?? heads[0], bare); if !twice.isEmpty { call.warn(String(twice.dropFirst())) } } else if let name {
                let (mine, twice) = merged(sorted.filter { $0.key.isEmpty || isSame($0.key, name) }), others = heads.filter { !isSame($0, name) }
                if !mine.isEmpty || presetName != nil || mask != nil || called != nil || isShut, let d = apart([(name, mine)] + others.map { ($0, sorted[$0] ?? [:]) }, named: name, "\(Read.list([name] + others)) are \(Read.count(others.count + 1, "effect")), so each was set by itself.\(twice)") { throw d }
                // (Only an effect that has one of these can be meant as well.)
                let has = named?.contains { d in bare.contains { n, v in Finder.pick(n, d.allParams) != nil || Settings.named(n, v, d) != nil } } ?? false
                let ways = others.map { "For \($0): \(call.again(["effect": .string($0), "settings": .object(sorted[$0] ?? [:])]))." } + (has ? ["For \(name): \(call.again(["effect": .string(name), "settings": .object(bare)]))."] : [])
                throw CommandError("The settings are for \(Read.list(heads)), and “effect” says “\(name)”. \(ways.joined(separator: " "))")
            } else if let d = apart(sorted.sorted { $0.key < $1.key }.map { ($0.key.isEmpty ? nil : $0.key, $0.value) }, isMore ? "These settings are not all of one effect, so each was set by itself." : "\(Read.list(heads)) are \(Read.count(heads.count, "effect")), so each was set by itself.") { throw d }
        }
        // "settings": {"preset": "Tight"}, as add_effect takes it
        if presetName == nil, let k = settings.keys.first(where: { Easing.key($0) == "preset" }), let t = settings[k]?.text { (presetName, settings[k]) = (t, nil) }
        // "settings": {"enabled": false}
        let every = ["all", "every", "everything", "*"].contains(name?.lowercased() ?? "")
        let off = settings.keys.first { ["enabled", "on", "active", "visible"].contains(Easing.key($0)) && settings[$0]?.bool != nil }
        let shut = settings.keys.first { ["disabled", "disable", "off", "bypass", "bypassed", "hidden", "hide", "muted", "mute"].contains(Easing.key($0)) && settings[$0]?.bool != nil }
        let on = flips ? false : try call.flag("enabled") ?? off.flatMap { settings[$0]?.bool } ?? shut.flatMap { settings[$0]?.bool }.map(!)
        for k in [off, shut] { if let k { settings[k] = nil } }
        if on == false, let name, clips.allSatisfy({ Finder.effect(name, $0) == nil }), let d = Words.known(name, [.transition]), case let c = try call.finder(call.project()).comp, let k = clips.first(where: { k in [true, false].contains { transition(k, start: $0, c)?.type == d.id } }) {
            throw CommandError("“\(d.name)” is a transition: it can't be switched off, only taken off. For that: \(Show.call("remove_transition", ["project": .str(call.found), "clip": .string(k.id), "transition": .string(d.id)])).")
        }
        // “Add one with add_effect” was the answer to this, and one was added.
        if on == false, presetName == nil, mask == nil, called == nil, settings.isEmpty, properties[Easing.key(name ?? "")] != .bool(true), clips.allSatisfy(\.effects.isEmpty) {
            return CommandResult("Nothing to switch off: \(Finder.some(clips)) \(clips.count == 1 ? "has" : "have") no effects.", data: Editing.data(clips.map(\.id)))
        }
        if on == nil, presetName == nil, mask == nil, called == nil, !settings.isEmpty, let d = try own(name, settings, call) ?? graded(name, settings, call) { throw d }
        if let name, behind(name) == "", on == nil, called == nil, settings.isEmpty || presetName == nil && settings.count == 1, let w = presetName ?? settings["look"]?.text, Words.noLook(w) { return try ungraded(w, call) }
        if let name, !every, clips.allSatisfy({ Finder.effect(name, $0) == nil }) {
            if let d = try property(name, settings.merging(presetName.map { ["preset": .string($0)] } ?? [:]) { a, _ in a }, on: on, call) { throw d }
            if let e = otherLook(name, clips, { k, e, look in
                var there: [String: JSON] = ["clip": k, "effect": e]
                if !settings.isEmpty { there["settings"] = .object(settings) }
                if let on { there["enabled"] = .bool(on) }
                return "To \(on == false && settings.isEmpty ? "switch that off" : "change that"): \(Show.call("set_effect", .object(there)))." + (on == false ? "" : " To put “\(look)” in its place: \(Show.call("apply_look", .object(settings.merging(["clip": k, "look": .string(look)]) { $1 }))).")
            }) { throw e }
            if on != false, mask == nil, base(name) == nil, let l = Words.look(name),
               let x = call.handed(to: "apply_look", without: "effect", settings.merging(["look": .string(l.name), "settings": .null, "enabled": .null]) { $1 }, "“\(l.name)” is a look, and \(Finder.some(clips, 4)) had none yet, so apply_look was used.") { throw x }
            if on != false, base(name) == nil, let x = habit(name, settings, call) { throw x }
            if on != false, base(name) == nil, let to = Words.place(name, except: "set_effect", onto: true), ["add_transition", "apply_motion", "apply_look"].contains(to.command) {
                // (A “dissolve” is a movement as well, unless one is at the cut.)
                if to.command == "add_transition" || !MotionWords.isBareFade(name), let d = Words.known(to.command == "add_transition" ? to.said : name, [.transition]), let x = try changed(d, clips, settings, presetName, call) { throw x }
                call.forget("enabled")
                if let x = handed(over: to, settings, presetName, call) { throw x }
            }
            // It gets there with these settings: that is what was asked for.
            if on != false, mask == nil, let b = base(name), clips.allSatisfy({ Finder.effect(b.id, $0) == nil }), case let d = (try? def(name, [.filter, .audio], "effect", over: clips.first { $0.kind.isVisual } ?? clips.first)) ?? b, let x = call.handed(to: "add_effect", without: "settings", (["effect": .string(name), "preset": presetName.map(JSON.string), "settings": settings.isEmpty ? nil : .object(settings)] as [String: JSON?]).compactMapValues { $0 }, "\(Finder.some(clips, 4)) had no \(d.name) yet, so it was added.") { throw x }
            // Before anything is said about its settings: that there is no such effect at all, or not on it.
            if clips.allSatisfy(\.effects.isEmpty) { do { _ = try def(name, [.filter, .audio], "effect") } catch let e as Elsewhere { throw CommandError(e.description) } }
            // (Seen: "effect": "glow", "enabled": false beside "preset": "black_white", all filled in. Only the last can be meant.)
            if let w = presetName, base(name)?.presets.contains(where: { Easing.key($0.name) == Easing.key(w) }) != true, let own = Words.known(w, [.filter, .audio])?.id ?? Words.look(w)?.name, clips.allSatisfy({ Finder.effect(own, $0) == nil }) {
                let isLook = EffectRegistry.shared[own] == nil, more: [String: JSON] = ["project": .str(call.found), "clip": .string(clips.map(\.id).joined(separator: ", ")), isLook ? "look" : "effect": .string(own)]
                throw CommandError("\(Finder.some(clips, 4)) \(clips.count == 1 ? "has" : "have") no effect “\(name)”, and “\(w)” is \(isLook ? "a look" : "an effect") of its own. To put that on: \(Show.call(isLook ? "apply_look" : "add_effect", .object(more))).")
            }
            if clips.count == 1 { _ = try one(name, clips[0]) }
        }
        /// What animate finds it by. (By the name of its kind it is the one in which the setting is.)
        func head(_ e: Effect, _ d: EffectDef) -> String {
            guard clips.count == 1, clips[0].effects.filter({ $0.type == d.id }).count > 1 else { return d.id }
            return name.map { Finder.isKind($0, e, clips[0]) } ?? true ? clips[0].called(e) == d.name ? d.name : d.id : e.id
        }
        if settings.contains(where: { $1.object != nil || $0 == "from" }), let e = try clips.lazy.compactMap({ k in k.effects.isEmpty ? nil : try name == nil ? fitting(settings, presetName, k, call) : Finder.effect(name ?? "", k) }).first, let d = EffectRegistry.shared[e.type], let x = moved(d, as: head(e, d), named: name, settings, presetName, call) { throw x }
        guard !settings.isEmpty || presetName != nil || on != nil || mask != nil || called != nil else {
            guard let e = clips.lazy.compactMap({ k in name.map { Finder.effect($0, k) } ?? k.effects.last }).first else { throw CommandError("\(Finder.some(clips)) \(clips.count == 1 ? "has" : "have") no effects. Add one with add_effect.") }
            // (After “contrast” an example with that.)
            let own = EffectRegistry.shared[e.type].flatMap { d in name.flatMap { Words.about($0, d) }.flatMap { d.param($0.setting) } }.map { s -> JSON in [s.id: .number(seen(s))] }
            throw CommandError("Say what to change in “settings”, or “preset” or “enabled”, like \(call.again(["settings": own ?? Settings.other(e)])).")
        }
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable(), s = Setter(call: call, comp: f.comp.id)
            var done: [(clip: ID, changes: [String])] = [], ids: [ID] = [], without: [Clip] = [], odd: String?, held: [String] = [], some = false
            func each(_ k: Clip) throws -> [(Clip, String?, Effect?, [String: JSON])] {
                if every { return k.effects.map { (k, $0.id, nil, settings) } }
                guard !settings.isEmpty, presetName == nil, on == nil, mask == nil, called == nil, clips.count == 1 || (try? one(name, k)) != nil else { return [(k, name, nil, settings)] }
                return holders(try name == nil ? fitting(settings, nil, k, call) : one(name, k), name, settings, k).map { (k, name, $0.effect, $0.settings) }
            }
            for (k, name, which, settings) in try clips.flatMap(each) {
                if clips.count > 1, (try? one(name, k)) == nil { without.append(k); continue }
                let e = try which ?? (name == nil ? fitting(settings, presetName, k, call) : one(name, k))
                guard let d = EffectRegistry.shared[e.type] else { throw CommandError("The effect “\(e.type)” isn't in this version, so it can't be changed. remove_effect takes it off.") }
                var said: [String] = [], settings = settings, word = presetName
                // (Its presets are looks, and there are more of those. The usual one is all of the look that is there, and not none.)
                if d.id == ChimeraFX.effect, let w = word {
                    let isUsual = plain.contains(Easing.key(w))
                    if isUsual || isShare(w) { settings["strength"] = settings["strength"] ?? (isUsual ? .number(100) : .string(w)) } else { settings["look"] = settings["look"] ?? .string(w) }
                    word = nil
                }
                // “Contrast” and how much is about that setting, and not about all of the tool.
                let about = name.flatMap { e.id == $0.lowercased() || Easing.key(k.called(e)) == Easing.key($0) ? nil : Words.about($0, d) }
                aim(&word, &settings, at: about?.setting, d, is: true)
                turn(&settings, about, d, is: true)
                if let w = word, let m = meant(w, d, settings, now: e.params, on: .string(k.id), old: e.id, call) {
                    // A preset takes the place of everything that was set, and words that are only like its name are no reason for that.
                    if let n = m.preset, !isAsItCame(e, d) {
                        throw CommandError("“\(d.name)” has no preset “\(w)”. The nearest is “\(n)”, and it would replace the settings that \(e.id) has now. To put it on: \(Show.call("set_effect", ["clip": .string(k.id), "effect": .string(e.id), "preset": .string(n)])). Presets: \(d.presets.map(\.name).joined(separator: ", ")).")
                    }
                    if !m.said.isEmpty { call.warn(m.said) }
                    word = m.preset
                    settings.merge(m.settings) { a, _ in a }
                } else if let w = word, !d.presets.isEmpty, telling(w, d).isEmpty, Effects.called(w, d) == nil {
                    call.warn("“\(w)” is the effect itself and none of its presets, so its settings stayed. Presets: \(d.presets.map(\.name).joined(separator: ", ")).")
                    word = nil
                }
                if let n = word {
                    let v = try preset(n, d, on: .string(k.id), as: e.id, call)
                    // (One that isn't there takes nothing back.)
                    if plain.contains(Easing.key(n)) || Effects.called(n, d) != nil {
                        Edits.change(k.id, f.comp.id, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].params = v.values.compactMapValues { Prop($0) }.filter { a, q in d.param(a).map { Prop($0.def) != q } ?? false } } }
                        if JSON.from(p.comp(f.comp.id)?.clip(k.id)?.effects.first { $0.id == e.id }?.params) != JSON.from(e.params) { said.append("preset \(v.name)") }
                    }
                }
                if let called, case let new = ownName(called, d), new != e.name {
                    Edits.change(k.id, f.comp.id, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].name = new; x.keepNames(of: k) } }
                    said.append("it was called “\(k.called(e))”")
                    if let x = p.comp(f.comp.id)?.clip(k.id) { isTaken(new, e.id, x, call) }
                }
                if e.enabled, flips || on == false, let name, let x = parts([name], e, k), !x.stay.isEmpty {
                    if x.gone.isEmpty, clips.count > 1 { without.append(k); continue }
                    guard let s = x.gone.first else { throw CommandError("\(k.label) has \(Show.named(e, k)) with \(values(x.stay, e)). “\(name)” isn't set in it. To switch all of it off: \(Show.call("set_effect", ["clip": .string(k.id), "effect": .string(e.id), "enabled": false])).") }
                    call.warn("That switched off \(values(x.stay, e)) of \(k.label) as well. To take off only its \(s.id): \(Show.call("set_effect", ["clip": .string(k.id), "effect": .string(e.id), "enabled": true, "settings": .object([s.id: s.def.json])])).")
                }
                if let on = flips ? !e.enabled : on, on != e.enabled { Edits.change(k.id, f.comp.id, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].enabled = on } }; said.append(on ? "on" : "off") }
                if let mask {
                    let none = isNoMask(mask), m = k.masks.first { $0.id == mask || Easing.key($0.name) == Easing.key(mask) }
                    guard none || m != nil else { throw CommandError("\(k.label) has no mask “\(mask)”.\(k.masks.isEmpty ? " Add one with add_mask." : " It has: \(k.masks.map(\.id).joined(separator: ", ")).")") }
                    if let m { tellTaken(m.id, by: k.called(e), k, call) }
                    Edits.change(k.id, f.comp.id, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].mask = m?.id } }
                    if m?.id != e.mask { said.append(m.map { "\(isOutside($0) ? "everywhere but" : "only") inside mask \($0.id)" } ?? "everywhere") }
                }
                var known: [(name: String, value: JSON)] = [], rest = settings
                // (One of the two leaves the other as it is.)
                if let spot = Finder.place(d) { for n in settings.keys.sorted() where ["x", "y"].contains(Easing.key(n)) { known.append(("\(e.id).\(spot.id).\(Easing.key(n))", settings[n] ?? .null)); rest[n] = nil } }
                var notes: [String] = []
                let given = Settings.read(rest, d, about: about?.setting, note: { notes.append($0) })
                if given.isEmpty, known.isEmpty, case let names = rest.filter({ Missing.says($1, $0) }).keys.sorted(), !names.isEmpty { odd = odd ?? (name == nil && k.effects.count > 1 ? "no effect on \(k.label) has a setting \(Read.list(names.map { "“\($0)”" }, "or")). \(k.effects.compactMap { x in EffectRegistry.shared[x.type].map { "\(Show.effect(x, k)) has: \($0.allParams.map(\.id).joined(separator: ", "))." } }.joined(separator: " "))" : Settings.unknown(names, d)); held += notes } else { some = true; notes.forEach(call.warn) }
                known += given.map { ("\(e.id).\($0.spec.id)", $0.value) }
                if let at = call["at"] { for x in try Motion.key(known, at: at, [k], f, call, in: &p) { said += x.changes } } else { for x in known { if let t = try s.set(k.id, x.name, x.value, in: &p) { said.append(t) } } }
                Edits.change(k.id, f.comp.id, in: &p) { x in
                    guard let i = x.effects.firstIndex(where: { $0.id == e.id }) else { return }
                    said += Settings.wake(&x.effects[i].params, for: given.map(\.spec.id), d, note: call.warn).map { "\($0.spec.id) \($0.spec.describe($0.value))" }
                    if call["at"] == nil, given.contains(where: { $0.spec.id == "color" }), isPlain(d, given.map(\.spec.id) + x.effects[i].params.keys) { x.effects[i].params["style"] = Prop(.text("solid")); said.append("style Solid") }
                }
                said += join(k, f.comp.id, in: &p).map { "\($0.name) \($0.change)" }
                let now = p.comp(f.comp.id)?.clip(k.id) ?? k
                // (A preset and what was changed of it, sent again, end where they were.)
                if !said.isEmpty, now.effects.first(where: { $0.id == e.id }) != e { done.append((k.id, ["\(now.effects.first { $0.id == e.id }.map { Show.named($0, now) } ?? d.name): \(said.map { $0.replacingOccurrences(of: "\(d.id).", with: "") }.joined(separator: ", "))"])) }
                ids.append(e.id)
            }
            if ids.isEmpty { throw CommandError("None of these clips has \(name.flatMap { every ? Optional<String>.none : "an effect “\($0)”" } ?? "an effect"): \(Finder.some(clips)).") }
            // “It is like that already” was read as done.
            if let odd, !some, done.isEmpty { throw CommandError("Nothing was changed: \(odd)") }
            held.forEach(call.warn)
            if !without.isEmpty { call.warn("\(Finder.some(without)) \(without.count == 1 ? "doesn't" : "don't") have that effect.") }
            return ((done, ids, f.comp.id, p), called != nil && settings.isEmpty && presetName == nil && on == nil && mask == nil ? "Rename effect" : "Change effect settings")
        }
        look(for: ids, p, comp, call)
        return CommandResult(done.isEmpty ? "Nothing to change: it is like that already." : Editing.said(done, p.comp(comp)) + ".", data: Editing.data(done.map(\.clip), ["effect": .str(ids.first)]))
    }

    /// “Contrast” and “warm” are single settings of a tool that can hold more of them, and what else is set in it doesn't go with them. Nothing when only they are set, or when the tool itself was named.
    private static func parts(_ names: [String], _ e: Effect, _ k: Clip) -> (gone: [ParamSpec], stay: [ParamSpec], none: [String])? {
        guard idle.contains(e.type), let d = EffectRegistry.shared[e.type], !names.isEmpty else { return nil }
        let set = d.allParams.filter { s in s.id != "mix" && e.params[s.id].map { $0 != Prop(s.def) } ?? false }
        var gone: Set<String> = [], none: [String] = []
        for n in names {
            // ("e5.contrast")
            let w = n.lowercased().hasPrefix(e.id + ".") ? String(n.dropFirst(e.id.count + 1)) : n
            guard e.id != w.lowercased(), Easing.key(k.called(e)) != Easing.key(w), let a = Words.about(w, d) else { return nil }
            // (A cold picture isn't “warm”.)
            if let s = set.first(where: { $0.id == a.setting }), let v = e.params[s.id], v.isAnimated || a.value.flatMap(Double.init).map({ $0 * v.value.number > 0 }) ?? true { gone.insert(s.id) } else { none.append(n) }
        }
        // (A frequency and the color for “colorize” do nothing by themselves.)
        let stay = set.filter { s in !gone.contains(s.id) && !["lowFrequency", "midFrequency", "midWidth", "highFrequency", "channel"].contains(s.id) && !(s.condition.map { gone.contains($0.param) } ?? false) }
        return (set.filter { gone.contains($0.id) }, stay, none)
    }

    /// "exposure 0.5 and saturation 20%"
    private static func values(_ list: [ParamSpec], _ e: Effect) -> String { Read.list(list.map { "\($0.id) \(Show.prop(e.params[$0.id] ?? Prop($0.def), $0))" }) }

    static func remove(_ call: Call) throws -> CommandResult {
        try byID(call)
        var names = try call.names("effect")
        // "look": "vhs" names it as well. What was named and isn't there leaves everything as it is.
        if names.isEmpty { names = call.takeRest { n in call.limits.contains(n) && call.rest[n].map { Read.number($0) == nil && $0.text != nil } ?? false }.compactMap(\.value.text) }
        let all = names.contains { ["all", "everything", "*"].contains($0.lowercased()) }
        if names.isEmpty, case let odd = call.limits, !odd.isEmpty, case let clips = try call.finder(call.project()).editable(), let k = clips.first(where: { !$0.effects.isEmpty }), let e = k.effects.last {
            throw CommandError("Nothing was removed: remove_effect doesn't take \(Read.list(odd.map { "“\($0)”" }, "or")). \(k.label) has: \(k.effects.map { Show.effect($0, k) }.joined(separator: ", ")). \(k.effects.count > 1 ? "Say which with “effect”, or \"all\"." : "To take it off: \(Show.call("remove_effect", ["project": .str(call.found), "clip": .string(k.id), "effect": .string(e.id)])).")")
        }
        // “VHS and fade in” went on in one call, so it comes off in one: the effect here, and the movement where that goes.
        if !all, !names.isEmpty, case let on = try call.finder(call.project()).editable() {
            func isThere(_ n: String) -> Bool { has(n, on) }
            names = names.flatMap { several($0, on: on) }.flatMap { n in isThere(n) ? [n] : apart(Wanted(name: n)).map(\.name) }
            // (“Strong vhs” is the one that is there, when there is only one. Of a tool for colors only “strong contrast” goes, and what else is set in it stays.)
            names = names.map { n in !isThere(n) && Words.ready(n, [.filter, .audio]) == nil ? dose(n).flatMap { x in Words.known(x.of.name, [.filter, .audio]).flatMap { d in on.allSatisfy { $0.effects.filter { $0.type == d.id }.count < 2 } && isThere(x.of.name) ? x.of.name : nil } } ?? n : n }
            let others = names.filter { !isThere($0) }
            if names.count > 1, !others.isEmpty, others.allSatisfy(isElse), others.count < names.count || MotionWords.meant(names.joined(separator: " and ")).count != names.count, let batch = Op.find("batch") {
                // (The effects last: when one of the others isn't there, the answer tells which effects are.)
                let each = others + (others.count < names.count ? [names.filter(isThere).joined(separator: ", ")] : [])
                throw Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": .array(each.map { .object(call.asked.merging(["op": "remove_effect", "effect": .string($0)]) { $1 }) })], note: "Not all of these are effects, so each was taken off by itself.")
            }
        }
        // A transition, and what add_effect made a movement or a property of the clip of, are no effects.
        if !all, case let name = names.joined(separator: " and "), names.count == 1 || names.count > 1 && MotionWords.meant(name).count == names.count, case let f = try call.finder(call.project()), case let clips = try f.editable(), clips.allSatisfy({ c in names.allSatisfy { Finder.effect($0, c) == nil } }) {
            let w = Easing.key(names[0]), k = said[w]?.name ?? (zooms[w] == nil ? w : "zoom"), n = proper[k] ?? k
            let isFlip = w.hasPrefix("flip") && clips.contains { $0.prop("scale").value.components?.contains { $0 < 0 } ?? false } && !f.comp.clips.contains { $0.transitionIn?.type == "flip" }
            let isCut = !MotionWords.isBareFade(names[0]) && Words.known(names[0], [.transition]).map { d in clips.contains { k in [true, false].contains { transition(k, start: $0, f.comp)?.type == d.id } } } ?? false
            if properties[k] == nil, !isFlip, let t = Words.place(names[0], except: "remove_effect"), isCut || t.command == "add_transition", let d = call.handed(to: "remove_transition", without: "effect", ["transition": .string(names[0])], "“\(t.sure || isCut ? names[0] : t.name)” is a transition, so remove_transition was used.") { throw d }
            // A movement comes off where a clip arrives or leaves with it. (“Fade in and out” is both.)
            let moves = properties[w] == nil && said[w] == nil ? MotionWords.meant(name).compactMap { PresetRegistry.shared.motion($0)?.id } : [], ends: [(MotionPreset.Group, String)] = moves.isEmpty ? [] : [(.enter, "in"), (.leave, "out")]
            let off = ends.map { g, side in (clips: clips.filter { c in MotionPreset.applied(g, to: c, comp: f.comp, size: Sizing.natural(c, f.project, f.comp)).map { moves.contains($0.preset.id) } ?? false }.map(\.id).joined(separator: ", "), side: side) }.filter { !$0.clips.isEmpty }, told = "“\(name)” is a motion, so clear_animation was used."
            if let x = off.first, off.allSatisfy({ $0.clips == x.clips }), let d = call.handed(to: "clear_animation", without: "effect", ["clip": .string(x.clips), "property": .string(off.map(\.side).joined(separator: ", "))], told) { throw d }
            if off.count > 1, let batch = Op.find("batch") { throw Detour(op: batch, args: ["project": .str(call.found), "ops": .array(off.map { ["op": "clear_animation", "clip": .string($0.clips), "property": .string($0.side)] })], note: told) }
            if properties[k] == .bool(true), let d = try property(names[0], [:], on: false, call) { throw d }
            func ids(_ l: [Clip]) -> JSON { .string(l.map(\.id).joined(separator: ", ")) }
            // (A motion that isn't at one of the ends is only keyframes once it is there, so what moves is named.)
            func moving(_ c: Clip) -> [String] { c.props.filter(\.value.isAnimated).keys.sorted() }
            if let m = PresetRegistry.shared.motion(moves.first ?? name), ![.enter, .leave].contains(m.group), let c = clips.first(where: { !moving($0).isEmpty }), case let all = moving(c), case let on = clips.filter({ moving($0) == all }) {
                let ways = all.map { Show.call("clear_animation", ["project": .str(call.found), "clip": ids(on), "property": .string($0)]) }
                throw CommandError("\(Finder.some(clips, 4)) \(clips.count == 1 ? "has" : "have") no effect “\(name)”. If the motion is meant: on \(Finder.some(on)) \(Read.list(all)) \(all.count == 1 ? "moves" : "move"). To stop \(all.count == 1 ? "that" : "one of them"): \(Read.list(ways, "or")).")
            }
            // The value that a clip has anyway. (Where it moves and is at it for most of the time, only the movement has to go.)
            func back(_ n: String, _ v: JSON, _ isOff: (Clip) -> Bool) throws {
                let off = clips.filter(isOff), told = call.warnings, other = off.filter { c in var p = f.project; return (try? Setter(call: call, comp: f.comp.id).set(c.id, n, v, in: &p)) != nil }
                call.hush(to: told)
                if off.isEmpty { return }
                let way = other.isEmpty ? Show.call("clear_animation", ["project": .str(call.found), "clip": ids(off), "property": .string(n)]) : Show.call("set", ["project": .str(call.found), "clip": ids(other), "set": .object([n: v])])
                throw CommandError("“\(names[0])” is no effect: every clip has \(k == w ? "it" : "a \(n)"). To set it back: \(way).")
            }
            if w == "crop" { try back("crop", 0) { $0.props.keys.contains { $0.hasPrefix("crop") } } }
            if isFlip, case let l = clips.filter({ $0.prop("scale").value.components?.contains { $0 < 0 } ?? false }), !l.isEmpty { throw CommandError("“\(names[0])” is no effect: \(Finder.some(l)) \(l.count == 1 ? "itself is" : "themselves are") mirrored. To set it back: \(Show.call("set", ["project": .str(call.found), "clip": ids(l), "set": ["flip": "none"]])).") }
            if ["speed", "slowmotion"].contains(k) { try back("speed", 1) { $0.speed != 1 } }
            if ["blend", "blendmode"].contains(k) { try back("blend", "normal") { $0.blend != .normal } }
            if k == "fit" { try back("fit", "fit") { $0.fit != .fit } }
            if properties[k] != nil, ["scale", "position", "rotation", "opacity", "volume"].contains(n), let usual = clips.lazy.compactMap({ Finder.slot(n, $0, note: { _ in })?.spec.def }).first {
                try back(n, n == "scale" ? 100 : usual.json) { c in Finder.slot(n, c, note: { _ in }).map { $0.prop(c) != Prop($0.spec.def) } ?? false }
            }
        }
        if !all, !names.isEmpty, let on = try? call.finder(call.project()).editable() {
            for n in names where on.allSatisfy({ Finder.effect(n, $0) == nil }) { if let e = otherLook(n, on, { k, e, _ in "To take it off: \(Show.call("remove_effect", ["clip": k, "effect": e]))." }) { throw e } }
        }
        var drawn: [ID] = []
        let (done, there, comp, p): ([(clip: ID, changes: [String])], String, ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable(), there = "\(Finder.some(clips)) \(clips.count == 1 ? "has" : "have")"
            var done: [(clip: ID, changes: [String])] = [], other: String?
            drawn = []
            for k in clips where !k.effects.isEmpty {
                if names.isEmpty, k.effects.count > 1 { throw CommandError("\(k.label) has \(k.effects.count) effects: \(k.effects.map { Show.effect($0, k) }.joined(separator: ", ")). Say which, or \"all\".") }
                var gone = (all || names.isEmpty ? k.effects : clips.count > 1 ? names.compactMap { Finder.effect($0, k) } : try names.map { try one($0, k) }).reduce(into: [Effect]()) { l, e in if !l.contains(where: { $0.id == e.id }) { l.append(e) } }, back: [String] = []
                // (“Glow” beside “Glow 2” is the other one.)
                if !all, let e = gone.first(where: { e in names.contains { Finder.isKind($0, e, k) && Finder.effect($0, k)?.id == e.id } && names.contains { Easing.key($0) == Easing.key(k.called(e)) && !Finder.isKind($0, e, k) } }), let o = k.effects.last(where: { x in x.type == e.type && !gone.contains { $0.id == x.id } }) { gone.append(o) }
                if !all, let e = gone.first(where: { e in names.contains { Finder.isKind($0, e, k) } }), case let left = k.effects.filter({ x in x.type == e.type && !gone.contains { $0.id == x.id } }), !left.isEmpty { call.warn("\(k.label) still has \(Read.list(left.map { Show.named($0, k) })).") }
                for e in all ? [] : gone {
                    guard let x = parts(names.filter { Finder.effect($0, k)?.id == e.id }, e, k) else { continue }
                    // (All that is set in it was named, so the tool goes.)
                    if x.stay.isEmpty { if !x.gone.isEmpty, !x.none.isEmpty { call.warn("\(Read.list(x.none.map { "“\($0)”" }, "or")) wasn't set in \(Show.named(e, k)).") }; continue }
                    gone.removeAll { $0.id == e.id }
                    let way = "To take all of it off: \(Show.call("remove_effect", ["clip": .string(k.id), "effect": .string(e.id)]))."
                    let none = x.none.isEmpty ? "" : "\(Read.list(x.none.map { "“\($0)”" }, "or")) isn't set in it."
                    if x.gone.isEmpty { other = other ?? "\(k.label) has \(Show.named(e, k)) with \(values(x.stay, e)). \(none) \(way)"; continue }
                    Edits.change(k.id, f.comp.id, in: &p) { c in if let i = c.effects.firstIndex(where: { $0.id == e.id }) { for s in x.gone { c.effects[i].params[s.id] = nil } } }
                    back.append("\(Show.named(e, k)): \(x.gone.map { "\($0.id) \(Show.prop(e.params[$0.id] ?? Prop($0.def), $0)) → \($0.describe($0.def))" }.joined(separator: ", "))")
                    call.warn("\(k.label) keeps \(Show.named(e, k)) with \(values(x.stay, e)). \(none.isEmpty ? "" : none + " ")\(way)")
                }
                if gone.isEmpty {
                    if !back.isEmpty { done.append((k.id, back)) }
                    continue
                }
                Edits.change(k.id, f.comp.id, in: &p) { x in x.effects.removeAll { e in gone.contains { $0.id == e.id } } }
                back += join(k, f.comp.id, in: &p).map { "\($0.name) \($0.change)" }
                func draws(_ e: Effect) -> Bool { EffectRegistry.shared[e.type]?.kind == .generator }
                if k.kind == .solid, gone.contains(where: draws), !k.effects.contains(where: { e in draws(e) && !gone.contains { $0.id == e.id } }) { drawn.append(k.id) }
                done.append((k.id, back + ["\(gone.map { Show.look($0) == nil ? k.called($0) : Show.named($0, k) }.joined(separator: ", ")) removed"]))
            }
            if done.isEmpty, names == [ChimeraFX.effect] { throw CommandError("\(there) no look to remove.") }
            if done.isEmpty, let other { throw CommandError(clips.count > 1 ? "\(there) no effect “\(names.joined(separator: ", "))” to remove. \(other)" : other) }
            if done.isEmpty, !names.isEmpty, !all { throw CommandError("\(there) no effect “\(names.joined(separator: ", "))” to remove.") }
            if !done.isEmpty, !all, case let odd = names.filter({ n in clips.allSatisfy { Finder.effect(n, $0) == nil } }), !odd.isEmpty { call.warn("None of these clips has \(Read.list(odd.map { "“\($0)”" }, "or")).") }
            return ((done, there, f.comp.id, p), "Remove effects")
        }
        // What a generator shows is its effect. Two plain areas were left when "the clouds and the stripes" should go.
        let bare = drawn.compactMap { (id: ID) -> Clip? in p.comp(comp)?.clip(id) }
        if !bare.isEmpty {
            let one = bare.count == 1, way = Show.call("delete_clips", ["clip": .string(bare.map(\.id).joined(separator: ", "))])
            // (The clip of a generator has no color of its own.)
            let clear = bare.allSatisfy { $0.prop("color").value.color.a < 0.01 }
            call.warn("\(Finder.some(bare)) \(clear ? "\(one ? "shows" : "show") nothing now" : "\(one ? "is only a plain area" : "are only plain areas") of one color now"): that effect was \(one ? "its" : "their") picture. To take \(one ? "the clip" : "the clips") out as well: \(way).")
        }
        return CommandResult(done.isEmpty ? "Nothing to remove: \(there) no effects." : Editing.said(done, p.comp(comp)) + ".", data: Editing.data(done.map(\.clip)))
    }

    static func reorder(_ call: Call) throws -> CommandResult {
        try byID(call)
        let name = try call.text("effect"), to = try call.text("to") ?? ""
        let (k, _): (Clip, ID) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), e = try one(name, k)
            guard let i = k.effects.firstIndex(where: { $0.id == e.id }) else { throw CommandError("\(k.label) has no such effect.") }
            let last = k.effects.count - 1, at: Int
            switch Easing.key(to) {
            case "first", "top", "start", "beginning": at = 0
            case "last", "bottom", "end": at = last
            case "up", "earlier": at = i - 1
            case "down", "later": at = i + 1
            default:
                guard let n = Int(to) else { throw CommandError("“to” can be first, last, up, down or a place from 1 to \(last + 1), not “\(to)”.") }
                at = n - 1
            }
            Edits.change(k.id, f.comp.id, in: &p) { x in let e = x.effects.remove(at: i); x.effects.insert(e, at: at.clamped(0, last)) }
            return ((p.comp(f.comp.id)?.clip(k.id) ?? k, f.comp.id), "Reorder effects of “\(k.name)”")
        }
        return CommandResult("\(k.label) runs its effects in this order now: \(k.effects.map { Show.effect($0, k) }.joined(separator: ", ")).", data: Editing.data([k.id]))
    }

    static func copy(_ call: Call) throws -> CommandResult {
        try byID(call, "effects", of: "from")
        let only = try call.names("effects").filter { $0.lowercased() != "all" }, replace = try call.flag("replace") ?? false, props = try call.flag("properties") ?? false
        let (text, ids): (String, [ID]) = try call.edit { p in
            let f = try call.finder(p), from = try f.clip("from"), to = try f.editable("to").filter { $0.id != from.id }
            guard !to.isEmpty else { throw CommandError("“to” only names the clip the effects come from.") }
            var list = only.isEmpty ? from.effects : try only.flatMap { several($0, on: [from]) }.map { try one($0, from) }
            // (A clip has one look, so of several only the last would arrive. The one for the whole picture goes before one in a mask.)
            let looks = list.filter { $0.type == ChimeraFX.effect }, look = looks.last { $0.mask == nil } ?? looks.last, spare = looks.filter { $0.id != look?.id }
            list.removeAll { e in spare.contains { $0.id == e.id } }
            guard !list.isEmpty || props else { throw CommandError("\(from.label) has no effects to copy.\(from.props.isEmpty ? "" : " With \"properties\": true its scale, opacity and so on are copied.")") }
            var done: [Clip] = [], made: [(clip: ID, ids: [ID])] = [], had: [Clip] = [], old: [(clip: Clip, effects: [Effect])] = [], used: Set<ID> = [], odd: [(clip: Clip, effect: String)] = []
            // What add_effect and apply_look leave out where pictures and texts are named together stays out here, too.
            let all = isAll(call["to"]), seen = (all ? to + [from] : to).contains { $0.kind.isVisual && ![.text, .shape, .null].contains($0.kind) }
            let named: Set<String> = Set((call["to"]?.string() ?? "").components(separatedBy: CharacterSet.alphanumerics.inverted))
            func can(_ k: Clip, _ e: Effect, alone: Bool = false) -> Bool {
                let d = EffectRegistry.shared[e.type]
                if d?.kind == .audio { return k.kind.hasAudio }
                guard k.kind.isVisual, let d else { return k.kind.isVisual }
                if d.stage == .shaky { return k.kind == .video }
                guard seen, !alone, [.text, .shape].contains(k.kind) else { return true }
                return !isFrame(d) && (d.id != ChimeraFX.effect || named.contains(k.id))
            }
            for k in to {
                let fit = list.filter { can(k, $0) }
                if !(all && k.kind == .audio) { odd += list.filter { !can(k, $0) }.map { (k, from.called($0)) } }
                if fit.isEmpty, !props { continue }
                // (What they read of each other by its id, they read of the copies.)
                var like = from
                like.effects = fit
                var copy = [like]
                copy[0].effects = fit.map { $0.copy(p.newID("e")) }
                Timeline.readCopies(&copy, of: [like])
                var new = copy[0].effects
                // An animated effect fits its movement to the clip it lands on.
                if from.duration > k.duration + 0.05, new.contains(where: { $0.params.values.contains { ($0.keys.last?.t ?? 0) > k.duration } }) {
                    for i in new.indices { for (n, q) in new[i].params where !q.keys.isEmpty { var q = q; q.stretchKeys(by: k.duration / from.duration); new[i].params[n] = q } }
                }
                // Sent once more, they would show twice.
                let isThere = new.map { n in has(k, n) }, stays = replace ? !fit.isEmpty && inOrder(k, new) : isThere.contains(true)
                if stays {
                    had.append(k)
                    new = zip(new, isThere).compactMap { $1 ? nil : $0 }
                    if new.isEmpty, !props { continue }
                }
                for (e, there) in zip(fit, isThere) where !(stays && there) { used.insert(e.id) }
                if !replace { old.append((k, alike(k, new))) }
                Edits.change(k.id, f.comp.id, in: &p) { x in
                    if replace, !stays { x.effects = [] }
                    x.add(new)
                    if props { Edits.look(of: copy[0], on: &x) }
                }
                done.append(k)
                if !new.isEmpty { made.append((k.id, new.map(\.id))) }
            }
            let names = list.filter { e in had.contains { can($0, e) } }.map(from.called).joined(separator: ", "), copied = list.filter { used.contains($0.id) }
            if done.isEmpty, !had.isEmpty { leftOut(odd, call); return (("Nothing was copied: \(Finder.some(had)) \(had.count == 1 ? "has" : "have") \(names) already, with the same settings as \(from.label).", had.map(\.id)), "Copy effects of “\(from.name)”") }
            if done.isEmpty, let k = to.first(where: { k in list.contains { can(k, $0, alone: true) } }) { throw CommandError("\(list.map(from.called).joined(separator: ", ")) of \(from.label) \(list.count == 1 ? "is" : "are") for footage, and there is no other footage here. To put \(list.count == 1 ? "it" : "them") on \(k.label) all the same: \(call.again(["from": .string(from.id), "to": .string(k.id)])).") }
            if done.isEmpty { throw CommandError("None of these clips can have the effects of \(from.label).") }
            leftOut(odd, call)
            if let look, !spare.isEmpty { call.warn("A clip has one look, so of those on \(from.id) only \(Show.named(look, from)) was copied, and not \(Read.list(spare.map { "\(Show.named($0, from))\($0.mask == nil ? "" : ", which has a mask")" })).") }
            if !had.isEmpty { call.warn("What \(Finder.some(had)) had already, with the same settings, \(had.count == 1 ? "it" : "they") didn't get a second time.") }
            doubled(old, p, call)
            if case let inside = copied.filter({ $0.mask != nil }), !inside.isEmpty { call.warn("\(Read.list(inside.map(from.called))) \(inside.count == 1 ? "works" : "work") \(inside.allSatisfy { e in from.masks.first { $0.id == e.mask }.map(isOutside) ?? false } ? "everywhere but" : "only") inside a mask on \(from.id). A mask isn't copied, so on \(Finder.some(done)) \(inside.count == 1 ? "it covers" : "they cover") the whole picture.") }
            return (("Copied \(copied.map(from.called).joined(separator: ", "))\(props ? (copied.isEmpty ? "" : " and ") + "the properties" : "") from \(from.label) to \(Finder.some(done))\(made.isEmpty ? "" : ": \(Show.made(made))").", done.map(\.id)), "Copy effects of “\(from.name)”")
        }
        return CommandResult(text, data: Editing.data(ids))
    }

    /// Says what some clips didn't get, once for all it goes for.
    static func leftOut(_ odd: [(clip: Clip, effect: String)], _ call: Call) {
        var groups: [(what: [String], clips: [Clip])] = []
        for n in odd.map(\.effect) where !groups.contains(where: { $0.what.contains(n) }) {
            let some = odd.filter { $0.effect == n }.map(\.clip)
            if let i = groups.firstIndex(where: { $0.clips.map(\.id) == some.map(\.id) }) { groups[i].what.append(n) } else { groups.append(([n], some)) }
        }
        for g in groups { call.warn("\(Read.list(g.what)) \(g.what.count == 1 ? "isn't" : "aren't") for \(Finder.some(g.clips, 4)), so \(g.what.count == 1 ? "it was" : "they were") left out there.") }
    }

    /// The clip has this effect, with the same settings.
    private static func has(_ k: Clip, _ e: Effect) -> Bool { k.effects.contains { same($0, e) } }
    private static func same(_ a: Effect, _ b: Effect) -> Bool { a.type == b.type && a.enabled == b.enabled && a.mask == b.mask && a.params == b.params }
    /// It has just these and no others.
    private static func inOrder(_ k: Clip, _ new: [Effect]) -> Bool { k.effects.count == new.count && zip(k.effects, new).allSatisfy(same) }
    /// Effects of the clip that are of the same kind as new ones.
    private static func alike(_ k: Clip, _ new: [Effect]) -> [Effect] { k.effects.filter { o in o.type != "controls" && new.contains { $0.type == o.type } } }
    /// They go on showing under the new ones. Only a look isn't there any more: another one took its place.
    private static func doubled(_ old: [(clip: Clip, effects: [Effect])], _ p: Project, _ call: Call) {
        func isThere(_ e: Effect, _ k: Clip) -> Bool { p.comps.contains { $0.clip(k.id)?.effects.contains { $0.id == e.id } ?? false } }
        let gone = old.map { o in (clip: o.clip, effects: o.effects.filter { !isThere($0, o.clip) }) }.filter { !$0.effects.isEmpty }
        if let g = gone.first { call.warn("The new look took the place of \(gone.count == 1 ? "\(Read.list(g.effects.map { Show.named($0, g.clip) })) on \(g.clip.label)" : "the one that \(Finder.some(gone.map(\.clip))) had"): a clip has one look.") }
        let old = old.map { o in (clip: o.clip, effects: o.effects.filter { isThere($0, o.clip) }) }.filter { !$0.effects.isEmpty }, clips = old.map(\.clip), all = old.flatMap(\.effects)
        guard let one = old.first else { return }
        let what = Read.list(old.count == 1 ? all.map { Show.named($0, one.clip) } : all.map(\.type).reduce(into: []) { l, t in if !l.contains(t) { l.append(t) } }.map { EffectRegistry.shared[$0]?.name ?? $0 })
        call.warn("\(Finder.some(clips)) had \(what) already, and \(all.count == clips.count ? "that one shows" : "those show") as well. To keep only the new \(all.count == clips.count ? "one" : "ones"): \(Show.call("remove_effect", ["project": .string(p.id), "clip": .string(clips.map(\.id).joined(separator: ", ")), "effect": .string(all.map(\.id).joined(separator: ", "))])).")
    }

    static func stack(_ call: Call) throws -> CommandResult {
        let name = try call.text("stack") ?? "", replace = try call.flag("replace") ?? false, all = PresetRegistry.shared.stacks
        guard let s = Words.stack(name) else {
            if let p = dosed(name), p.strength.contains("%"), let d = stack(p, "stack", call) { throw d }
            if let d = call.detour("stack", name) { throw d }
            let other = Words.elsewhere(name, except: "apply_stack")
            if !other.isEmpty { throw CommandError("There is no stack “\(name)”.\(other)") }
            throw CommandError(all.isEmpty ? "There are no effect stacks in this version. Add effects one by one with add_effect." : "There is no stack “\(name)”.\(Words.meant(name, all.map(\.name))) Stacks: \(all.map(\.name).joined(separator: ", ")).")
        }
        // (Beside times, too, what else was said is no setting of its effects.)
        let odd = call.rest.keys.contains { times[Easing.key($0)] != nil } ? call.takeRest { times[Easing.key($0)] == nil }.map(\.name) : [], idle = odd.isEmpty ? [] : ["apply_stack doesn't take \(Read.list(odd.map { "“\($0)”" }, "or")), so \(odd.count == 1 ? "it was" : "they were") ignored."]
        if let x = try part([["stack": .string(s.name)]], call) {
            let note = [x.note] + idle + (replace ? ["The effects that the clip has stay under it."] : [])
            throw Detour(op: x.op, args: x.args.filter { !["stack", "replace"].contains($0.key) }.merging(["name": .string(s.name)]) { a, _ in a }, note: note.joined(separator: " ")).about(try call.projectID())
        }
        idle.forEach(call.warn)
        let (text, ids, fx, comp, new): (String, [ID], [ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), all = try f.editable(), clips = once(all.filter(\.kind.isVisual), call)
            guard !clips.isEmpty else { throw CommandError("“\(s.name)” changes pictures, and \(Finder.some(all)) \(all.count == 1 ? "is" : "are") sound.") }
            var fx: [ID] = [], each: [(clip: ID, ids: [ID])] = [], names = "", had: [(clip: Clip, effects: [Effect])] = [], old: [(clip: Clip, effects: [Effect])] = [], odd: [(clip: Clip, effect: String)] = [], bare: [ID] = []
            for k in clips {
                let new = zip(s.effects, s.names).compactMap { e, name -> Effect? in
                    guard let d = EffectRegistry.shared[e.type] else { call.warn("“\(e.type)” isn't in this version, so “\(s.name)” goes without it."); return nil }
                    if isSmall(k, for: d, beside: clips) { odd.append((k, d.name)); return nil }
                    var x = Effect(id: p.newID("e"), type: d.id, params: e.params.filter { d.param($0.key) != nil }.mapValues { Prop($0) })
                    x.name = name
                    return x
                }
                if new.isEmpty, odd.contains(where: { $0.clip.id == k.id }) { bare.append(k.id); continue }
                // Sent once more, all of it would show twice.
                if replace ? inOrder(k, new) : new.allSatisfy({ n in has(k, n) }) { had.append((k, k.effects.filter { e in new.contains { same($0, e) } })); continue }
                if !replace { old.append((k, alike(k, new))) }
                fx += new.map(\.id)
                each.append((k.id, new.map(\.id)))
                names = clips.count == 1 ? new.map { Show.effect($0, k) }.joined(separator: ", ") : ""
                Edits.change(k.id, f.comp.id, in: &p) { x in if replace { x.effects = [] }; x.add(new) }
            }
            let there = had.map(\.clip), on = clips.filter { k in !there.contains { $0.id == k.id } && !bare.contains(k.id) }
            leftOut(odd, call)
            if on.isEmpty, let e = had.first?.effects.first {
                let one = had.count == 1, way = Show.call("set_effect", ["project": .string(p.id), "clip": .string(there.map(\.id).joined(separator: ", ")), "effect": .string(one ? e.id : e.type), "settings": Settings.other(e)])
                return (("Nothing was added: \(Finder.some(there)) \(one ? "has" : "have") “\(s.name)” already\(one ? ": \(had[0].effects.map { Show.effect($0, had[0].clip) }.joined(separator: ", "))" : ""). To change one of its effects: \(way).", there.map(\.id), [], f.comp.id, p), "Apply “\(s.name)”")
            }
            if !had.isEmpty { call.warn("\(Finder.some(there)) had it already and didn't get it a second time.") }
            doubled(old, p, call)
            let made = clips.count == 1 ? "" : " (\(s.effects.map { EffectRegistry.shared[$0.type]?.name ?? $0.type }.joined(separator: " + ")))"
            return (("Added “\(s.name)”\(made) to \(Finder.some(on)): \(names.isEmpty ? Show.made(each) : names).", clips.map(\.id), fx, f.comp.id, p), "Apply “\(s.name)”")
        }
        look(for: fx, new, comp, call)
        return CommandResult(text, data: Editing.data(ids, ["effects": .list(fx)]))
    }

    // MARK: Looks

    /// The simple values that are declared; the rest of what ChimeraFX understands (film, print, halation, shadowColor…) works too.
    private static let amounts = ["exposure", "contrast", "saturation", "temperature", "teal_orange", "fade", "grain", "vignette", "glow", "black_white"]

    /// Values as the look builder wants them: it counts from -100 to 100, and 0 changes nothing. Stops, fractions, words and 1.2 for a little more, which many people write, are read as such.
    static func described(_ given: [String: JSON], _ note: (String) -> Void) throws -> [String: JSON] {
        var out = given
        for (k, v) in given.sorted(by: { $0.key < $1.key }) {
            let key = ["brightness": "exposure", "warmth": "temperature", "temp": "temperature"][Easing.key(k)] ?? Easing.key(k)
            guard let r = ChimeraFX.ingredients.first(where: { Easing.key($0.key) == key })?.range, v != .bool(true) else { continue }
            if Easing.key(v.text ?? "") == "none" { out[k] = 0; continue }
            let s = ParamSpec(id: key, name: k, kind: .number, def: .number(0), range: r, unit: .percent)
            if let w = v.text, let by = Read.step(w, s) {
                out[k] = .string("\(by < 0 ? "-" : "+")=\(abs(by).short)")
                note("“\(k)”: “\(w)” was read as \(abs(by).short) \(by < 0 ? "less" : "more").")
                continue
            }
            if let w = v.text, Read.isAmount(w, s) {
                out[k] = .number(try Read.value(v, s, old: .number(0), name: k, Read.Scene(frame: .zero), note: note).number)
                continue
            }
            guard let n = Read.number(v), n.value != 0 else { continue }
            if key == "temperature", let e = Read.kelvin(k, v, { "\"\(k)\": \($0.short)" }) { throw e }
            let x = n.value, plain = n.unit != "%" && n.unit != "x", some = ["exposure", "contrast", "saturation", "vibrance"].contains(key)
            // (120 is more than there can be, and 120 % of what it was in most programs.)
            let times = n.unit == "x" ? x : x > 100 && x <= 300 ? x / 100 : isFactor(v) && Easing.key(k) != "exposure" ? x : 0
            var y = x
            if some, times > 0 {
                y = (key == "exposure" ? log2(times) * 500 : (times - 1) * 1000).rounded() / 10
                note("“\(k)” counts from 0, where nothing changes: \(v.text ?? "") was read as \(y.short).")
            } else if plain, key == "exposure", abs(x) <= 3 {
                y = x * 50
                note("“\(k)” \(x.short) was read as stops: \(y.short), where 50 is one stop.")
            } else if plain, abs(x) < 1 {
                y = x * 100
                note("“\(k)” goes to 100, so \(x.short) was read as \(y.short).")
            }
            let z = y.clamped(r.lowerBound, r.upperBound)
            if z != y { note("“\(k)” goes from \(r.lowerBound.short) to \(r.upperBound.short), so \(y.short) became \(z.short).") }
            if z != x { out[k] = .number(z) }
        }
        return out
    }

    /// 1.2 for a fifth more. ("+2" is two more.)
    private static func isFactor(_ v: JSON) -> Bool { Read.number(v).map { $0.unit.isEmpty && $0.value > 1 && $0.value <= 3 } ?? false && v.text?.hasPrefix("+") != true }

    /// "+=17" and "+17" count from what is there. (Stops are written with a plus.)
    private static func raised(_ k: String, _ j: JSON, _ now: Double, _ note: (String) -> Void) -> Double? {
        guard let t = j.text, case let own = ["+=", "-="].contains(t.prefix(2)), own || t.hasPrefix("+") && now != 0 && k != "exposure", let n = Read.number(.string(String(t.dropFirst(own ? 2 : 1))))?.value else { return nil }
        if !own { note("“\(k)”: “\(t)” was read as a change, \(now.short) + \(n.short) = \((now + n).short). To set it to \(n.short) write \(n.short).") }
        return now + (t.hasPrefix("-") ? -n : n)
    }

    /// What values make of the look a clip has: they change it, and are a grade of their own where there is none. "+=17" counts from what is there.
    private static func graded(_ values: [String: JSON], on old: String, _ call: Call) throws -> (json: String, name: String, kept: Bool) {
        let base = (try? JSON.parse(old)).flatMap { $0["passes"] == nil ? nil : $0 }, gray = base?["passes"]?.array?.first?["tools"]?.array?.contains { $0["type"]?.text == "blackWhite" } ?? false
        func isNone(_ j: JSON) -> Bool { j.bool == false || Read.number(j)?.value == 0 }
        let some = values.contains { !isNone($0.value) }
        var v = values, kept: [String] = []
        for (k, j) in values {
            let now = base.map { ChimeraFX.amount(of: k, in: $0) } ?? 0, isGray = k == "blackAndWhite"
            if let n = raised(k, j, now, call.warn) { v[k] = .number(n) }
            // Many send every value there is, with a 0 for those they say nothing about.
            else if isNone(j), isGray ? some || !gray : some && base != nil { v[k] = nil; if isGray ? gray : now != 0 { kept.append(isGray ? "black_white" : k) } }
        }
        guard !v.isEmpty else { throw CommandError(whichLook) }
        if let one = kept.min() { call.warn("0 beside other values says nothing, so the look keeps its \(Read.list(kept.sorted())). To take \(kept.count == 1 ? "it" : "one of them") out: \(Show.call("apply_look", ["clip": call["clip"] ?? "all", one: 0])).") }
        guard let base else { v["name"] = v["name"] ?? "Grade"; return (try ChimeraFX.build(from: .object(v)), "a grade from your values", false) }
        v["base"] = base
        let name = base["name"]?.text ?? "Grade"
        return (try ChimeraFX.build(from: .object(v)), name == "Grade" ? "" : "the look “\(name)”", true)
    }

    private static let whichLook = "Say which “look” (all of them: \(Show.call("list_effects", ["kind": "looks"]))), or values like \"exposure\": 15, \"contrast\": 15, \"temperature\": 20."

    /// Some looks, and the call for the first of them.
    private static func looks(like word: String? = nil, for clip: JSON, _ more: [String: JSON] = [:]) -> String {
        let all = LookStore.shared.all, first = word.map(Library.looks(fitting:)) ?? [], rest = ["Golden Reel", "Honey Hour", "Teal & Orange", "Noir"].compactMap { n in all.first { $0.name == n } } + all
        let some = (first + rest).reduce(into: [String]()) { l, x in if !l.contains(x.name) { l.append(x.name) } }.prefix(8)
        guard let one = some.first else { return whichLook }
        return "Say which look, like \(some.joined(separator: ", ")) (all \(all.count): \(Show.call("list_effects", ["kind": "looks"]))): \(Show.call("apply_look", .object(more.merging(["clip": clip, "look": .string(one)]) { _, b in b })))"
    }

    /// The effect that is meant where the name of a look should stand: “vhs”, and “film grain”, although a look is described with these words.
    static func effect(for look: String) -> EffectDef? {
        guard Words.look(look, asked: true) == nil, !Words.noLook(look), values(in: look) == nil, let d = Words.known(look, [.filter]) ?? named(in: look) else { return nil }
        return isCalled(d, look) || Words.anyLook(look) == nil ? d : nil
    }
    /// The effect in “subtle vhs” and “arcade crt”.
    private static func named(in look: String) -> EffectDef? { Words.ready(look, [.filter])?.def ?? Words.portion(look, [.filter]).flatMap { Words.known($0.of, [.filter]) } }
    static func isCalled(_ d: EffectDef, _ name: String) -> Bool { [d.id, d.name].contains { Easing.key($0) == Easing.key(name) } }
    /// “Dreamy glow” names one. (“Soft, dreamy” and “warm golden hour” only lead to one, and say what a look is like.)
    private static func isNamed(_ d: EffectDef, in name: String) -> Bool { let w = Op.words(name); return [d.id, d.name].map(Op.words).contains { x in w.indices.contains { w[$0...].starts(with: x) } } }

    /// What is put on a new clip by the name of a look, and what that is called: the look, as strong as was said, or the effect if it is one.
    static func over(_ j: JSON, own: [String: JSON] = [:], preset: String? = nil, _ call: Call) throws -> (put: Wanted, name: String) {
        let j = Call.percents(j)
        if let n = j.text, let d = effect(for: n) {
            call.warn("“\(d.name)” is an effect and no look, so it was put on as an effect.")
            return (Wanted(name: d.id, settings: own, preset: parted(n, nil, [.filter], call).preset), d.name)
        }
        // (“Warmer” changes the look that is there, and here is none yet.)
        let wish = j.text.flatMap { n in Words.look(n) == nil ? values(in: n)?.of : nil }
        if let wish { call.warn("“\(j.text ?? "")” is no look, so \(Read.list(wish.sorted { $0.key < $1.key }.map { "“\($0.key)” was set to \($0.value.string())" })).") }
        let part = j.text.flatMap(dosed), l = try look(named: wish.map { .object($0) } ?? part.map { .string($0.look) } ?? j, call)
        if let preset, !isShare(preset), !plain.contains(Easing.key(preset)) { call.warn("“\(l.name)” is a look and has no presets, so “\(preset)” was left out.") }
        let how = part?.strength ?? preset.flatMap { isShare($0) ? $0 : nil }
        return (Wanted(name: ChimeraFX.effect, settings: (how.map { ["strength": .string($0)] } ?? [:]).merging(own) { $1 }.merging(["look": .string(l.json)]) { $1 }), l.name)
    }

    /// A look by its name, as JSON (whole, or only its tools), or in a file, checked and as ChimeraFX writes it.
    static func look(named j: JSON, _ call: Call) throws -> (json: String, name: String) { try look(named: j, note: call.warn) }
    static func look(named j: JSON, note: (String) -> Void) throws -> (json: String, name: String) {
        var u = Call.unpacked(j)
        guard u != .object([:]), u != .array([]) else { throw CommandError(whichLook) }
        // (“Teal/orange” is no path.)
        if let s = u.text, s.contains("/") && ("/~".contains(s.prefix(1)) || s.contains(".")) || s.lowercased().hasSuffix(".cube") {
            let url = URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
            if s.lowercased().hasSuffix(".cube") { return (try Files.patiently(s) { try ChimeraFX.importCube(url) }, url.deletingPathExtension().lastPathComponent) }
            guard let d = try? Files.patiently(s, { try Places.read(url) }), let x = try? JSON.parse(d) else { throw CommandError("There is no look in \(url.path). It can be a .cube file, or a look saved as JSON.") }
            u = x
        }
        if u.object != nil || u.array != nil {
            let whole: JSON = u.array.map { ["format": "chimerafx.look", "version": 2, "name": "Look", "passes": [["name": "Base", "tools": .array($0)]]] } ?? u
            // {"name": "Teal Punch", "strength": 50} is a look by its name, and how much of it. (With values it is one of its own that is called so.)
            if let n = whole["name"]?.text, case let o = (whole.object ?? [:]).filter({ $0.key != "name" }), o.keys.allSatisfy({ ["strength", "amount", "intensity"].contains(Easing.key($0)) }) {
                let l = try look(named: .string(n), note: note)
                return o.isEmpty ? l : (try ChimeraFX.build(from: .object(try described(["look": .string(l.name), "name": .string(l.name), "strength": o.first?.value ?? 100], note))), l.name)
            }
            // {"exposure": 10, "grain": 20} in “look” is a description, not a look.
            if whole["passes"] == nil, whole["tools"] == nil { return (try ChimeraFX.build(from: .object(try described(whole.object ?? [:], note))), whole["name"]?.text ?? "Grade") }
            let c = try ChimeraFX.check(whole.string())
            c.warnings.forEach(note)
            return (c.json, c.name)
        }
        let word = u.text ?? ""
        guard effect(for: word) == nil, let l = Words.anyLook(word) else {
            if Words.noLook(word) { throw CommandError("“\(word)” is no look. To take one off: \(Show.call("remove_effect", ["clip": "<the clip>", "effect": .string(ChimeraFX.effect)])).") }
            if let v = values(in: word) { throw CommandError("“\(word)” is no look. As a look of its own: \(JSON.object(["look": .object(v.of.mapValues(exact))]).string()). To change the one that is there: \(Show.call("apply_look", .object(asked(v).merging(["clip": "<the clip>"]) { $1 }))).") }
            // (What only has to do with the word, like a title for “default”, is no answer to that.)
            let other = Words.place(word, except: "apply_look").flatMap { $0.sure && $0.what != "a sound effect" ? " " + $0.hint : nil }
            throw CommandError("There is no look called “\(word)”.\(other ?? " There are: \(LookStore.shared.all.map(\.name).joined(separator: ", ")).")")
        }
        let fit = Library.looks(fitting: word), k = Easing.key(word)
        if ![Easing.key(l.name), Easing.key(l.id), Easing.key(l.name) + "look"].contains(k), !word.contains("/"), !Op.words(word).joined(separator: " ").contains(Op.words(l.name).joined(separator: " ")) {
            let others = (fit.count > 1 ? fit : LookStore.shared.all.filter { $0.category == l.category }).filter { $0.id != l.id }.prefix(5).map(\.name)
            note("There is no look called “\(word)”, so “\(l.name)” was taken.\(others.isEmpty ? "" : " Others like it: \(others.joined(separator: ", ")).")")
        }
        return (l.json, l.name)
    }

    /// What stands behind the name of the tool: “chimeraFX: Honey Hour”, “look - Noir”. "" for the tool alone, nil for other names.
    static func behind(_ name: String) -> String? {
        guard !Words.isLook(name) else { return nil }
        guard let r = name.range(of: #"^\s*(chimera[\s_-]*(fx)?|(colou?r[\s_-]*)?grade|looks?)([\s._:/-]*looks?\b)?([\s._:/(-]+|$)"#, options: [.regularExpression, .caseInsensitive]) else { return Easing.key(name).hasPrefix("chimerafx") ? "" : nil }
        return name[r.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " .:/()-_\"'“”"))
    }

    /// The way add_effect takes it: {"effect": "Honey Hour"}, {"effect": "chimeraFX", "settings": {"strength": 70}}. Refused, it came 35 times in a row.
    /// An effect beside a look is none of the look's values: both are put on.
    static func beside(_ given: inout [String: JSON], _ rest: inout [String: JSON]) throws {
        if let n = given["look"]?.text, !rest.keys.contains(where: { Easing.key($0).hasPrefix("effect") }), let all = together(n) {
            given.merge(all.values) { a, _ in a }
            given["look"] = nil
            if !all.names.isEmpty { rest["effect"] = .array(all.names.map(JSON.string)) }
        }
        guard let key = rest.keys.first(where: { ["effect", "effectname", "effects"].contains(Easing.key($0)) }), let v = rest.removeValue(forKey: key).map({ Call.unpacked($0) }), let put = Op.find("add_effect"), let batch = Op.find("batch") else { return }
        if let n = given["look"]?.text, behind(n) == "" { given["look"] = nil }
        var looks = given["look"]?.text.map { Words.noLook($0) ? [] : [$0] } ?? [], fx: [JSON] = []
        for j in v.array ?? v.strings?.map({ .string($0) }) ?? [v] {
            guard let n = j.text ?? j.field("type", "effect", "name", "id")?.text else { fx.append(j); continue }
            if let l = behind(n) ?? (Words.known(n, [.filter, .audio]) == nil && Words.look(n) != nil ? n : nil) {
                if !l.isEmpty, !looks.contains(where: { Words.anyLook($0)?.id == Words.anyLook(l)?.id }) { looks.append(l) }
            } else if !MotionWords.isNone(n) { fx.append(j) }
        }
        if looks.count > 1 {
            let ways = looks.prefix(2).map { Show.call("apply_look", .object(given.merging(["look": .string($0)]) { $1 })) }
            throw CommandError("A clip has one look, and “\(looks[0])” and “\(looks[1])” are two. Send the one that is meant: \(ways.joined(separator: " or ")).")
        }
        if let l = looks.first {
            // ({"look": {"contrast": 20}} beside it: values on top of that look.)
            if let o = given["look"].map({ Call.unpacked($0) })?.object { rest.merge(o) { a, _ in a } }
            given["look"] = .string(l)
        }
        // (One name that is no look is told or found where the look would be.)
        if given["look"] == nil, fx.count == 1, fx[0].text != nil { given["look"] = fx[0]; return }
        guard !fx.isEmpty else { return }
        // (One that isn't there is told here: in the batch it would be a step that nobody sent.)
        for n in fx.compactMap({ $0.text ?? $0.field("type", "effect", "name", "id")?.text }) where base(n) == nil { do { _ = try def(n, [.filter, .audio], "effect") } catch let e as CommandError { throw e } catch {} }
        let effect = fx.count == 1 ? fx[0] : JSON.array(fx)
        guard given["look"] != nil else { throw Detour(op: put, args: given.merging(rest) { a, _ in a }.merging(["effect": effect]) { $1 }, note: "An effect is no look, so add_effect was used.") }
        var add = given.filter { ["clip", "comp"].contains($0.key) }
        (add["op"], add["effect"]) = ("add_effect", effect)
        if let s = rest.keys.first(where: { ["settings", "params", "parameters", "options"].contains(Easing.key($0)) }) { add["settings"] = rest.removeValue(forKey: s) }
        throw Detour(op: batch, args: ["ops": [.object(given.merging(rest) { a, _ in a }.merging(["op": "apply_look"]) { $1 }), .object(add)]], note: "An effect is no part of a look, so it was given to add_effect.")
    }

    /// “Golden Reel and vhs” in the place of a look are both, “Honey Hour, more contrast” is that look with a value of its own, and “exposure 20, grain 30” are only values. (“Desaturated and warm” says what one look is like.)
    private static func together(_ name: String) -> (names: [String], values: [String: JSON])? {
        func isLook(_ n: String) -> Bool { Words.isLook(dosed(n)?.look ?? n) }
        guard name.utf8.count < 400, !name.contains(where: { "{[/".contains($0) }), !isLook(name), values(in: name) == nil, let op = Op.find("apply_look") else { return nil }
        let all = pieces(name.replacingOccurrences(of: #"\s+but\s+"#, with: ", ", options: [.regularExpression, .caseInsensitive])), looks = all.filter(isLook)
        var fx: [String] = [], own: [String: JSON] = [:]
        for n in all where !isLook(n) {
            if let v = values(in: n) { own.merge(asked(v)) { $1 } }
            else if let r = n.range(of: #"\s*[\s:=]\s*[-+]?\d+(\.\d+)?\s*%?$"#, options: .regularExpression), let a = op.arg(String(n[..<r.lowerBound])), amounts.contains(a.name) { own[a.name] = .string(n[r].trimmingCharacters(in: CharacterSet(charactersIn: " :="))) }
            else { fx.append(n) }
        }
        guard all.count > 1, fx.allSatisfy({ n in base(n).map { !looks.isEmpty || !idle.contains($0.id) } ?? ["apply_motion", "add_transition"].contains(Words.place(n, except: "apply_look", onto: true)?.command) }) else { return nil }
        if looks.isEmpty { guard fx.isEmpty ? all.allSatisfy({ $0.contains(where: \.isNumber) }) : own.isEmpty && fx.contains(where: { base($0) != nil }) && Words.anyLook(name) == nil else { return nil } }
        return (looks + fx, own)
    }

    /// “More contrast” and “a bit warmer” name no look: they are values, and those change the one that is there. `whole`: “contrast 20” is what it is to have.
    private static func values(in words: String) -> (of: [String: JSON], whole: Set<String>)? {
        guard words.utf8.count < 400 else { return nil }
        let r = Style.read(words)
        guard !Op.words(words).contains("too"), !r.parts.isEmpty, r.parts.allSatisfy({ $0.kind == .grade }), r.without.isEmpty, r.unknown.isEmpty, r.spare.isEmpty else { return nil }
        return (r.parts.flatMap(\.ops).reduce(into: [:]) { o, x in for (k, v) in x where k != "op" { o[k] = v } }, Set(r.parts.filter(\.isValue).flatMap(\.ops).flatMap(\.keys)))
    }
    private static func asked(_ v: (of: [String: JSON], whole: Set<String>)) -> [String: JSON] { v.of.reduce(into: [:]) { $0[$1.key] = v.whole.contains($1.key) ? exact($1.value) : more($1.value) } }
    /// A small number as percent: a plain 2.5 would be read as stops, and a 1.2 as a fifth more.
    static func exact(_ j: JSON) -> JSON { j.double.map { abs($0) <= 3 && $0 != 0 ? .string("\($0.short)%") : j } ?? j }

    /// So much more or less than there is.
    private static func more(_ j: JSON) -> JSON { j.double.map { .string("+=\($0.short)") } ?? j }

    /// “None” takes off the look that is on the clips.
    private static func ungraded(_ word: String, _ call: Call) throws -> CommandResult {
        let on = try call.finder(call.project()).editable(), fx = on.flatMap(\.effects).filter { $0.type == ChimeraFX.effect }
        if !fx.isEmpty, let x = call.handed(to: "remove_effect", without: "look", ["effect": .list(fx.map(\.id)), "preset": .null, "settings": .null, "strength": .null], "“\(word)” is no look, so \(fx.count == on.count ? "the one that was there was" : "what was there of them was") taken off, by remove_effect.") { throw x }
        return CommandResult("Nothing to take off: \(Finder.some(on)) \(on.count == 1 ? "has" : "have") no look.", data: Editing.data(on.map(\.id)))
    }

    /// “Subtle cinematic”, “Golden Reel (strong)” and “Honey Hour 50%”: a look, and how much of it. (“Soft pastel” and “high key” say what it is like.)
    static func dosed(_ name: String) -> (look: String, strength: String)? {
        guard name.utf8.count < 200, !LookStore.shared.all.contains(where: { Easing.key($0.name) == Easing.key(name) }) else { return nil }
        if let r = name.range(of: #"[\s(,]+\d+(\.\d+)?\s*%\s*\)?\s*$"#, options: .regularExpression), r.lowerBound > name.startIndex { return (String(name[..<r.lowerBound]), name[r].filter { $0.isNumber || ".%".contains($0) }) }
        return Words.portion(name) { how, of in isShare(how) && Words.anyLook(of) != nil && (Words.known(of, [.filter]) == nil || Words.look(of) != nil) }.map { ($0.of, $0.how) }
    }
    /// “Subtle” is how much of a look there is to be, and none of the looks. (“Soft” and “low” say what one is like.)
    private static func isShare(_ how: String) -> Bool { Read.degree(how) != nil && Set(Op.words(how)).isDisjoint(with: ["soft", "light", "low", "high", "small", "large", "big", "minimal"]) }

    /// {"without": "grain"}, as `style` reads it.
    static func without(_ rest: inout [String: JSON]) -> String? {
        guard let k = rest.keys.first(where: { ["without", "exclude", "excluding"].contains(Easing.key($0)) }), let l = rest[k]?.strings, !l.isEmpty, !l.contains(where: { $0.range(of: #"^c\d+$"#, options: .regularExpression) != nil }) else { return nil }
        rest[k] = nil
        return l.map { ", no \($0)" }.joined()
    }

    /// How much of a stack is for `style` to say, which knows what each of its effects makes of that.
    private static func stack(_ p: (look: String, strength: String), _ arg: String, _ call: Call) -> Detour? {
        guard let s = PresetRegistry.shared.stacks.first(where: { Easing.key($0.name) == Easing.key(p.look) || Easing.key($0.id) == Easing.key(p.look) }) else { return nil }
        return call.handed(to: "style", without: arg, ["style": .string("\(s.name) \(p.strength)")], "“\(s.name)” is a stack of effects. style knows how to put on a part of it, so that was used.")
    }

    /// How much of a look: percent, or a word like “subtle”. There is no more than all of it.
    private static func share(_ call: Call) throws -> Double? {
        guard let w = call["strength"]?.text, let d = Read.degree(w) else {
            guard let v = try call.percent("strength"), case let s = v.clamped(0, 100) else { return nil }
            if s != v { call.warn("“strength” goes from 0 to 100, so \(v.short) became \(s.short).") }
            return s
        }
        let v = min(100, (d.times * 100).rounded())
        call.warn("“strength”: “\(w)” was read as \(v.short)%.")
        return v
    }

    static func look(_ call: Call) throws -> CommandResult {
        // (“Contrast 20%” isn't 20% of some look.)
        if let n = call["look"]?.text, values(in: n) == nil, let p = dosed(n) {
            call.put(.string(p.look), as: "look")
            if call.has("strength") { call.warn("“\(p.strength)” in “\(n)” was left out, as “strength” says how much of it.") } else { call.put(.string(p.strength), as: "strength") }
        }
        // The name of the tool is no look. It went from here to add_effect, and from there back again.
        if let n = call["look"]?.text, behind(n) == "" {
            call.forget("look")
            if !amounts.contains(where: call.has), call.rest.isEmpty {
                let on = try call.finder(call.project()).editable(), had = on.first { $0.effects.contains { $0.type == ChimeraFX.effect } }, share = try share(call)
                if had == nil || share == nil {
                    let name = had?.effects.last { $0.type == ChimeraFX.effect }.flatMap { Show.look($0) }
                    throw CommandError("“\(n)” is the tool, not one of its looks.\(had.map { " \($0.label) has \(name.map { "“\($0)”" } ?? "one") already." } ?? "") \(looks(for: call["clip"] ?? "all", share.map { ["strength": .number($0)] } ?? [:]))")
                }
            }
        }
        var asked: [String: JSON] = [:]
        if let n = call["look"]?.text, Words.noLook(n) {
            call.forget("look")
            if !amounts.contains(where: call.has), call.rest.isEmpty { return try ungraded(n, call) }
            call.warn("“\(n)” is no look, so only your values were used.")
        } else if let n = call["look"]?.text, !n.hasPrefix("{"), !n.contains(".") || values(in: n) != nil, Words.look(n) == nil {
            // What an effect is really called goes before a look that only has the word in it.
            let k = Easing.key(n), isEffect = EffectRegistry.shared.all.contains { $0.kind == .filter && (Easing.key($0.id) == k || Easing.key($0.name) == k) }
            if let v = values(in: n) {
                call.forget("look")
                call.warn("“\(n)” is no look, so \(Read.list(v.of.sorted { $0.key < $1.key }.map { "“\($0.key)” was \(v.whole.contains($0.key) ? "set to" : "changed by") \($0.value.string())" })).")
                asked = self.asked(v)
            } else if let e = named(in: n), Words.look(n, asked: true) == nil || isNamed(e, in: n), !amounts.contains(where: call.has), let x = call.handed(to: "add_effect", without: "look", ["effect": .string(n)], "“\(e.name)” is an effect, so add_effect was used.") {
                throw x
            } else if !isEffect, let d = Words.within(n, [.filter]), Words.anyLook(d.name) == nil, !amounts.contains(where: call.has), let x = call.handed(to: "add_effect", without: "look", ["effect": .string(d.id)], "“\(n)” has “\(d.name)” in it, which is an effect, so add_effect was used.") {
                // (“Old VHS tape” was a postcard. In “high contrast black and white” there is an effect as well, but that is what a look is called, too.)
                throw x
            } else if isEffect || Words.anyLook(n) == nil {
                if amounts.contains(where: call.has) {
                    call.forget("look")
                    // (An effect that was meant isn't there because of that.)
                    let other = Words.known(n, [.filter]).map { " “\($0.name)” is an effect, and it wasn't put on. For that: \(Show.call("add_effect", ["clip": call["clip"] ?? "all", "effect": .string($0.id)]))." } ?? ""
                    call.warn("There is no look called “\(n)”, so only your values were used.\(other)")
                } else if let to = Words.place(n, except: "apply_look", onto: call.has("clip")), to.what != "a sound effect", let x = call.detour("look", to) { throw x }
            }
        }
        let d = try def(ChimeraFX.effect, [.filter], "look"), strength = try share(call)
        var values: [String: JSON] = [:]
        for n in amounts { if let v = call[n] { values[n == "black_white" ? "blackAndWhite" : n] = v } }
        // A brightness of 1.2 is a fifth more light, and an exposure of 1.2 more than twice as much.
        if let v = values["exposure"], isFactor(v), call.written["exposure"] == "brightness" { values["exposure"] = .string("\(v.text ?? "")x") }
        // What its effect is called, and the mask it is to stay in.
        let own = call.takeRest { ["called", "mask"].contains(Easing.key($0)) }.reduce(into: [String: String]()) { o, x in o[Easing.key(x.name)] = x.value.text.flatMap { Easing.key(x.name) == "mask" && isNoMask($0) ? nil : $0 } }, called = own["called"].flatMap { ownName($0, d) }
        // (`graded` names the one that is meant.)
        let meant = call.takeRest { $0 == "lookEffect" }.first?.value.strings ?? []
        for r in call.takeRest({ times[Easing.key($0)] == nil }) { values[r.name] = r.value }
        let alone = (["look": call["look"] ?? .object(values), "strength": strength.map { .number($0) }] as [String: JSON?]).compactMapValues { $0 }
        var tool = [Wanted(name: d.id)], set: [String: JSON] = [:]
        let piece = try part(&tool, &set, nil, look: alone, inside: own["mask"] != nil, call)
        if case let when = call.takeRest(), !when.isEmpty, case let f = try call.finder(try call.project()) {
            _ = try f.editable()
            throw CommandError("A look lasts as long as its clip. For a part of the video: \(meanwhile(alone, Dictionary(when.map { ($0.name, $0.value) }) { a, _ in a }, f)).")
        }
        if let t = values["temperature"], let e = Read.kelvin("temperature", t, { v in meant.isEmpty ? call.again(["temperature": .number(v)]) : Show.call("set_effect", ["project": call["project"] ?? .null, "clip": call["clip"] ?? "all", "effect": .string(meant.joined(separator: ", ")), "settings": ["temperature": .number(v)]]) }) { throw e }
        values = try described(values, call.warn).merging(asked) { a, _ in a }
        var json: String?, name = "", changed = false, onTop: [String: JSON] = [:]
        if let j = call["look"], values.isEmpty || ![.object([:]), .array([])].contains(Call.unpacked(j)) {
            let l = try look(named: j, call)
            json = l.json
            name = "the look “\(l.name)”"
            // Values together with a look change that look.
            if values["blackAndWhite"]?.bool == false { values["blackAndWhite"] = nil }
            if !values.isEmpty {
                let base = try JSON.parse(l.json)
                for (k, j) in values { if let n = raised(k, j, ChimeraFX.amount(of: k, in: base), call.warn) { values[k] = .number(n) } }
                values["base"] = base
                (json, changed) = (try ChimeraFX.build(from: .object(values)), true)
            }
        } else { onTop = values }
        guard json != nil || strength != nil || !onTop.isEmpty else { throw CommandError(whichLook) }
        // In a mask or over a part of its clip it is one more, and the one for all of the picture stays.
        if piece != nil || own["mask"] != nil, let op = piece?.op ?? Op.find("add_effect") {
            guard let l = try json ?? (onTop.isEmpty ? nil : graded(onTop, on: "", call).json) else { throw CommandError(whichLook) }
            var set: [String: JSON] = ["look": .string(l)], args = (piece?.args ?? call.asked).filter { ["clip", "comp", "at", "duration", "lane"].contains($0.key) }
            if let strength { set["strength"] = .number(strength) }
            if let called { args[piece == nil ? "called" : "name"] = .string(called) }
            if let m = own["mask"] { args.merge(["mask": .string(m), "effect": .string(d.id), "settings": .object(set)]) { $1 } } else { args.merge(set) { $1 } }
            let note = piece?.note ?? "A look in a mask is an effect of its own, so add_effect was used."
            throw Detour(op: op, args: args, note: (call.warnings + [note]).joined(separator: " ")).about(try call.projectID())
        }
        let (text, ids, fx): (String, [ID], [ID]) = try call.edit { p in
            let f = try call.finder(p), all = try f.editable()
            var clips = once(all.filter(\.kind.isVisual), call)
            // "all" is about the footage: titles keep their colors unless they are named.
            let footage = clips.filter { [.video, .image, .comp, .adjustment].contains($0.kind) }
            var spared = ""
            // (Those that were named one by one are all meant.)
            let named = call["clip"].map(Call.unpacked)?.strings?.count ?? 0
            if clips.count > 1, named < clips.count, !footage.isEmpty, footage.count < clips.count {
                let rest = clips.filter { k in !footage.contains { $0.id == k.id } }
                spared = " A look is for footage: \(Finder.some(rest, 4)) kept \(rest.count == 1 ? "its" : "their") colors."
                clips = footage
            }
            guard !clips.isEmpty else { throw CommandError("A look changes pictures, and \(Finder.some(all)) \(all.count == 1 ? "is" : "are") sound.") }
            var fx: [ID] = [], none: [Clip] = [], off: [Clip] = [], built: [String: (json: String, name: String, kept: Bool)] = [:], got: [(json: String, name: String, share: Double?, kept: Bool, clips: [Clip])] = []
            for k in clips {
                // (One in a mask is for that part alone. Only how strong it is can be about that one, where there is no other.)
                let all = k.effects.filter { $0.type == d.id }, old = all.last { meant.contains($0.id) } ?? all.last { $0.mask == nil } ?? (json == nil && onTop.isEmpty ? all.last : nil), was = old?.params["look"]?.value.text ?? ""
                var json = json, name = name, share = strength, kept = false
                if !onTop.isEmpty {
                    let b = try built[was] ?? graded(onTop, on: was, call)
                    (built[was], json, name, kept) = (b, b.json, b.name, b.kept)
                    share = strength ?? old?.params["strength"]?.value.number
                }
                if json == nil, old == nil { none.append(k); continue }
                var e = old ?? Effect(id: p.newID("e"), type: d.id)
                if !e.enabled { e.enabled = true; off.append(k) }
                if let json { e.params["look"] = Prop(.text(json)) }
                // A new look shows completely unless it is told otherwise.
                if json != nil, onTop.isEmpty { e.params["strength"] = nil }
                if let strength { e.params["strength"] = strength >= 100 ? nil : Prop(.number(strength.clamped(0, 100))) }
                if let called { e.name = called }
                fx.append(e.id)
                if let json { if let i = got.firstIndex(where: { $0.json == json && $0.name == name && $0.share == share }) { got[i].clips.append(k) } else { got.append((json, name, share, kept, [k])) } }
                Edits.change(k.id, f.comp.id, in: &p) { x in
                    if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i] = e } else { x.add([e]) }
                    if called != nil { x.keepNames(of: k) }
                }
                if let called, let x = p.comp(f.comp.id)?.clip(k.id) { isTaken(called, e.id, x, call) }
            }
            if fx.isEmpty { throw CommandError("\(Finder.some(none)) \(none.count == 1 ? "has" : "have") no look yet. \(looks(for: call["clip"] ?? "all", strength.map { ["strength": .number($0)] } ?? [:]))") }
            let done = clips.filter { k in !none.contains { $0.id == k.id } }
            if !off.isEmpty { call.warn("The look on \(Finder.some(off)) was switched off, and is on again now.") }
            // (What each of many looks does would be too long to read.)
            let said = got.map { l in
                let one = l.clips.count == 1, verb = l.kept ? (one ? "keeps" : "keep") : one ? "has" : "have", what = l.name.isEmpty ? (one ? "its grade" : "their grade") : l.name
                return "\(Finder.some(l.clips)) \(verb) \(what)\(l.share.map { " at \($0.short)%" } ?? "")\(l.kept || changed ? " with your changes" : "")\(got.count > 3 ? "" : ": \(ChimeraFX.describe(l.json))")."
            }.joined(separator: " ")
            return ((got.isEmpty ? "The look on \(Finder.some(done)) shows at \((strength ?? 100).short)% now." : "\(said) It is the effect \(Show.made(zip(done, fx).map { ($0.id, [$1]) }))\(called.map { ", called “\($0)”" } ?? "").\(spared)", done.map(\.id), fx), "Grade \(done.count == 1 ? "“\(done[0].name)”" : "\(done.count) clips")")
        }
        return CommandResult(text, data: Editing.data(ids, ["effect": .str(fx.first), "effects": .list(fx)]))
    }

    // MARK: Masks and mattes

    /// Settings of a mask by name; gives what was said about each.
    private static func fill(_ m: inout Mask, _ list: [(name: String, value: JSON)], _ scene: Read.Scene, _ call: Call) throws -> [String] {
        var said: [String] = []
        let also = ["position": "center", "pos": "center", "scale": "size", "radius": "size", "softness": "feather", "blur": "feather", "soft": "feather", "grow": "expansion", "expand": "expansion", "points": "path", "outline": "path"]
        for (n, v) in list {
            let k = Easing.key(n)
            switch k {
            case "inverted", "invert", "inverse": guard let b = v.bool else { throw CommandError("“inverted” is true or false.") }; m.inverted = b; said.append(b ? "inverted" : "not inverted"); continue
            case "enabled", "on": guard let b = v.bool else { throw CommandError("“enabled” is true or false.") }; m.enabled = b; said.append(b ? "on" : "off"); continue
            case "name": m.name = v.text ?? m.name; said.append("called “\(m.name)”"); continue
            case "mode":
                guard let x = Mask.Mode.allCases.first(where: { $0.rawValue == v.text?.lowercased() }) else { throw CommandError("“mode” can be \(Read.list(Mask.Mode.allCases.map(\.rawValue), "or")), not \(Read.quoted(v)).") }
                m.mode = x; said.append("mode \(x.rawValue)"); continue
            case "shape", "type":
                let s = ["circle": "ellipse", "oval": "ellipse", "rect": "rectangle", "square": "rectangle", "box": "rectangle"][Easing.key(v.text ?? "")] ?? Easing.key(v.text ?? "")
                guard let x = Mask.Shape(rawValue: s) else { throw CommandError("“shape” can be ellipse, rectangle or path, not \(Read.quoted(v)).") }
                m.shape = x; said.append("shape \(x.rawValue)"); continue
            default: break
            }
            // One side alone leaves the other as it is.
            let side: (of: String, part: Int)? = ["x": ("center", 0), "centerx": ("center", 0), "y": ("center", 1), "centery": ("center", 1), "width": ("size", 0), "w": ("size", 0), "height": ("size", 1), "h": ("size", 1)][k]
            guard let s = Finder.pick(side?.of ?? also[k] ?? n, ClipProps.mask) else { call.warn("Masks have no “\(n)”, so it was ignored. They have: \(ClipProps.mask.map(\.id).joined(separator: ", ")), inverted, mode, enabled, name."); continue }
            let q = m.props[s.id] ?? Prop(s.def), was = q.value.point
            let j: JSON = side.map { .array($0.part == 0 ? [v, .string("\(was.y)%")] : [.string("\(was.x)%"), v]) } ?? v
            let new = try Read.value(j, s, old: q.value, name: "mask.\(s.id)", scene, note: call.warn)
            if !q.keys.isEmpty { call.warn("The keyframes of the mask's \(s.id) were removed.") }
            m.props[s.id] = new == s.def ? nil : Prop(new)
            if s.id == "path" { m.shape = .path }
            said.append("\(s.id) \(s.describe(new))")
        }
        return said
    }

    /// x, y, width and height, or left, top, right and bottom, as the middle and the size of a mask.
    static func box(_ o: inout [String: JSON]) -> (center: JSON, size: JSON)? {
        func find(_ names: String...) -> (key: String, value: Double, unit: String)? {
            for k in o.keys.sorted() where names.contains(Easing.key(k)) { if let n = o[k].flatMap(Read.number), ["", "%", "px"].contains(n.unit) { return (k, n.value, n.unit) } }
            return nil
        }
        let wide = find("width", "w"), high = find("height", "h")
        guard let x = find("x", "left"), let y = find("y", "top"), let a = wide ?? find("right"), let b = high ?? find("bottom") else { return nil }
        let all = [x, y, a, b], plain = all.allSatisfy(\.unit.isEmpty)
        // Parts of 1, percent, or pixels of the clip's picture.
        let px = all.contains { $0.unit == "px" } || (plain && all.contains { $0.value > 200 }), part = plain && all.allSatisfy { abs($0.value) <= 1 }
        let v = all.map { part ? $0.value * 100 : $0.value }, w = wide == nil ? v[2] - v[0] : v[2], h = high == nil ? v[3] - v[1] : v[3]
        guard w > 0, h > 0 else { return nil }
        // x and y are the top left corner, as nearly everywhere, unless the box would leave the picture or they name its middle.
        let middle = wide != nil && high != nil && !px && (v[0] + w > 100.5 || v[1] + h > 100.5 || (v[0] == 50 && v[1] == 50))
        for k in all { o[k.key] = nil }
        func pair(_ a: Double, _ b: Double) -> JSON { .list([a, b].map { "\(($0 * 100).rounded() / 100)\(px ? "px" : "%")" }) }
        return (middle ? pair(v[0], v[1]) : pair(v[0] + w / 2, v[1] + h / 2), pair(w, h))
    }

    /// A mask that was only there for an effect would cut the whole clip once no effect uses it any more, so it goes as well. Says which ones.
    static func unmask(from old: Project, to p: inout Project) -> [String] {
        var gone: [ID] = [], names: [String] = []
        for c in p.comps { for k in c.clips where k.masks.contains(where: \.enabled) {
            guard let was = old.comp(c.id)?.clip(k.id), case let loose = k.masks.filter({ m in m.enabled && was.effects.contains { $0.mask == m.id } && !k.effects.contains { $0.mask == m.id } }).map(\.id), !loose.isEmpty else { continue }
            gone += loose
            for e in was.effects where e.mask.map(loose.contains) ?? false { if case let n = plainly(e, was), !names.contains(n) { names.append(n) } }
            Edits.change(k.id, c.id, in: &p) { $0.masks.removeAll { loose.contains($0.id) } }
        } }
        return gone.isEmpty ? [] : ["\(gone.count == 1 ? "Mask \(gone[0]) was" : "Masks \(Read.list(gone)) were") only there for \(Read.list(names)), so \(gone.count == 1 ? "it was" : "they were") taken off."]
    }
    private static func plainly(_ e: Effect, _ k: Clip) -> String { Show.look(e).map { "the look “\($0)”" } ?? k.called(e) }

    static func addMask(_ call: Call) throws -> CommandResult {
        try byID(call)
        var list = call.takeRest()
        for a in ["shape", "center", "size", "feather", "rotation", "round", "inverted", "mode", "path"] { if let v = call[a] { list.append((a, v)) } }
        let effect = try call.text("effect")
        let (text, ids, masks): (String, [ID], [ID]) = try call.edit { p in
            let f = try call.finder(p), all = try f.editable(), clips = all.filter { $0.kind.isVisual }, deaf = all.filter { !$0.kind.isVisual }
            var masks: [ID] = [], said: [String] = [], had: [(clip: Clip, mask: ID)] = [], gone: [ID] = [], isOut = false
            if clips.isEmpty { throw CommandError("\(Finder.some(deaf)) \(deaf.count == 1 ? "is" : "are") sound: there is nothing to mask.") }
            if !deaf.isEmpty { call.warn("\(Finder.some(deaf)) \(deaf.count == 1 ? "is" : "are") sound and got no mask.") }
            for k in clips {
                var m = Mask(id: p.newID("k"), name: "Mask \(k.masks.count + 1)")
                said = try fill(&m, list, f.scene(k), call)
                isOut = isOutside(m)
                if m.shape == .path, m.props["path"] == nil { throw CommandError("A path mask needs its corners in “path”, in percent of the picture: [[10, 10], [90, 20], [50, 90]].") }
                let e = try effect.map { try one($0, k) }
                // Sent once more it would lie on the first one.
                if let o = k.masks.first(where: { o in (o.shape, o.mode, o.inverted, o.enabled, o.props) == (m.shape, m.mode, m.inverted, m.enabled, m.props) && (e.map { $0.mask == o.id } ?? !k.effects.contains { $0.mask == o.id }) }) { had.append((k, o.id)); continue }
                // (The one it had would cut the whole clip now.)
                let before = k.masks.map(\.id).first { id in e?.mask == id && !k.effects.contains { $0.mask == id && $0.id != e?.id } }
                if let before { gone.append(before) }
                Edits.change(k.id, f.comp.id, in: &p) { x in
                    x.masks.removeAll { $0.id == before }
                    x.masks.append(m)
                    if let e, let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].mask = m.id }
                }
                masks.append(m.id)
            }
            let there = had.map(\.clip), on = clips.filter { k in !there.contains { $0.id == k.id } }
            if on.isEmpty, let o = had.first { return (("Nothing was added: \(Finder.some(there)) \(there.count == 1 ? "has" : "have") this mask already (\(Read.list(had.map(\.mask)))). To change it: \(Show.call("set_mask", ["project": .string(p.id), "clip": .string(o.clip.id), "mask": .string(o.mask), "set": ["feather": 60]])).", there.map(\.id), had.map(\.mask)), "Add a mask") }
            if !there.isEmpty { call.warn("\(Finder.some(there)) had it already and didn't get a second one.") }
            if !gone.isEmpty { call.warn("An effect has one mask, so \(gone.count == 1 ? "this one took the place of \(gone[0])" : "these took the place of \(Read.list(gone))").") }
            return (("Added \(on.count == 1 ? "mask \(masks[0])" : "masks \(masks.joined(separator: ", "))") to \(Finder.some(on))\(said.isEmpty ? "" : ": \(said.joined(separator: ", "))").\(effect == nil ? "" : isOut ? " The effect works everywhere but inside it." : " The effect only works inside it.")", clips.map(\.id), masks), "Add a mask")
        }
        return CommandResult(text, data: Editing.data(ids, ["mask": .str(masks.first), "masks": .list(masks)]))
    }

    /// Alone it leaves everything but its inside. (One that takes away starts from all of the picture.)
    private static func isOutside(_ m: Mask) -> Bool { m.inverted != (m.mode == .subtract) }

    private static func mask(_ name: String?, _ k: Clip) throws -> Mask {
        guard let first = k.masks.first else { throw CommandError("\(k.label) has no masks. Add one with add_mask.") }
        guard let name else { return first }
        if let m = k.masks.first(where: { $0.id == name || Easing.key($0.name) == Easing.key(name) }) { return m }
        // “ellipse” is the one of that shape, when there is only one.
        let shape = ["circle": "ellipse", "oval": "ellipse", "rect": "rectangle", "box": "rectangle", "square": "rectangle"][Easing.key(name)] ?? Easing.key(name)
        if case let same = k.masks.filter({ $0.shape.rawValue == shape }), same.count == 1 { return same[0] }
        throw CommandError("\(k.label) has no mask “\(name)”. It has: \(k.masks.map { "\($0.id) “\($0.name)”" }.joined(separator: ", ")).")
    }

    static func setMask(_ call: Call) throws -> CommandResult {
        let list = try call.settings("set", like: "{\"feather\": 120}").map { (name: $0.key, value: $0.value) }.sorted { $0.name < $1.name } + call.takeRest(), name = try call.text("mask")
        guard !list.isEmpty else { throw CommandError("Say what to change in “set”, like {\"feather\": 120}.") }
        let (text, id, m): (String, ID, ID) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip")
            var m = try mask(name, k)
            let said = try fill(&m, list, f.scene(k), call)
            Edits.change(k.id, f.comp.id, in: &p) { x in if let i = x.masks.firstIndex(where: { $0.id == m.id }) { x.masks[i] = m } }
            return (("Mask \(m.id) of \(k.label): \(said.isEmpty ? "nothing changed" : said.joined(separator: ", ")).", k.id, m.id), "Change a mask")
        }
        return CommandResult(text, data: Editing.data([id], ["mask": .string(m)]))
    }

    static func removeMask(_ call: Call) throws -> CommandResult {
        let name = try call.text("mask").flatMap { $0.lowercased() == "all" ? nil : $0 }
        let (text, ids): (String, [ID]) = try call.edit { p in
            let f = try call.finder(p), all = try f.editable(), clips = all.filter { !$0.masks.isEmpty }
            guard !clips.isEmpty else { throw CommandError("\(Finder.some(all)) \(all.count == 1 ? "has" : "have") no masks.") }
            var n = 0, free: [String] = []
            for k in clips {
                let gone = Set(try name.map { [try mask($0, k).id] } ?? k.masks.map(\.id))
                n += gone.count
                for e in k.effects where e.enabled && e.mask.map(gone.contains) ?? false { if case let n = plainly(e, k), !free.contains(n) { free.append(n) } }
                Edits.change(k.id, f.comp.id, in: &p) { x in
                    x.masks.removeAll { gone.contains($0.id) }
                    for i in x.effects.indices { if let m = x.effects[i].mask, gone.contains(m) { x.effects[i].mask = nil } }
                }
            }
            return (("Removed \(Read.count(n, "mask")) from \(Finder.some(clips)).\(free.isEmpty ? "" : " \(Show.big(Read.list(free))) \(free.count == 1 ? "works" : "work") on the whole picture now.")", clips.map(\.id)), "Remove masks")
        }
        return CommandResult(text, data: Editing.data(ids))
    }

    static func matte(_ call: Call) throws -> CommandResult {
        let by = call["by"] ?? .null, kind = try call.choice("kind", ["alpha", "luma"], also: ["brightness": "luma", "luminance": "luma", "shape": "alpha", "transparency": "alpha"]) ?? "alpha", inverted = try call.flag("inverted") ?? false
        let off = by.bool == false || by.text.map { ["none", "", "off", "remove"].contains($0.lowercased().trimmingCharacters(in: .whitespaces)) } ?? false
        let (text, ids): (String, [ID]) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip")
            if off {
                Edits.change(k.id, f.comp.id, in: &p) { $0.matte = nil }
                return ((k.matte == nil ? "\(k.label) had no matte." : "\(k.label) shows completely again.", [k.id]), "Remove a matte")
            }
            let m = try f.clip(by)
            guard m.id != k.id else { throw CommandError("A clip can't be its own matte: name the clip that gives the shape in “by”.") }
            guard k.kind.isVisual, m.kind.isVisual else { throw CommandError("Mattes work with pictures, and \((k.kind.isVisual ? m : k).label) isn't one.") }
            guard f.comp.clip(k.id) != nil, f.comp.clip(m.id) != nil else { throw CommandError("Both clips have to be in the same composition.") }
            var next = f.comp.clip(m.matte?.clip), seen: Set<ID> = []
            while let x = next, seen.insert(x.id).inserted { if x.id == k.id { throw CommandError("\(m.label) already shows through \(k.label); it can't go both ways.") }; next = f.comp.clip(x.matte?.clip) }
            Edits.change(k.id, f.comp.id, in: &p) { $0.matte = Matte(clip: m.id, kind: kind == "luma" ? .luma : .alpha, inverted: inverted) }
            if m.start > k.start + f.comp.frame || m.end < k.end - f.comp.frame { call.warn("\(m.id) runs \(Show.span(m)), and \(k.id) \(Show.span(k)): where there is no matte, \(inverted ? "all of it shows" : "nothing shows").") }
            return (("\(k.label) shows only \(inverted ? "outside" : "inside") \(kind == "luma" ? "the bright parts of " : "")\(m.label) now, which isn't drawn itself.", [k.id]), "Matte for “\(k.name)”")
        }
        return CommandResult(text, data: Editing.data(ids))
    }
}
