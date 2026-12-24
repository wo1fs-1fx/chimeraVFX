import EditCore
import Foundation

/// What a call doesn't say: arguments that were sent empty, and needed ones that weren't sent at all.
enum Missing {
    // MARK: Empty

    /// What can be empty and say something with it: the words of a clip, and a name, a note or a tie to another clip that is to go.
    private static let words: Set<String> = ["text", "content", "words", "caption", "title", "name", "notes", "note", "comment", "label", "tag", "clipcolor", "labelcolor", "parent", "follow", "follows", "attachto", "link", "linked", "linkedto", "expression"]

    /// Many models send every argument there is, and leave those empty that they have nothing to say in. So an empty text counts as not given,
    /// unless it is a property or a setting that can be without one, like the title of a drawn window.
    static func says(_ v: JSON, _ name: String) -> Bool {
        guard v == .string("") || v == .null else { return true }
        let k = Easing.key(name.split(separator: ".").last.map(String.init) ?? name)
        return words.contains(k) || EffectRegistry.shared.all.contains { $0.params.contains { [.text, .media, .lut].contains($0.kind) && Easing.key($0.id) == k } }
    }

    /// The same for an argument of a command. Only where something is changed that is there already can anything be taken away.
    static func says(_ v: JSON, _ name: String, _ a: Arg?, of op: Op) -> Bool {
        guard v == .string("") else { return true }
        switch (op.name, a?.name) {
        case ("set", nil), ("set_effect", nil): return says(v, name)
        case ("set_lane", "name"), ("set_effect", "called"), (_, "text"), (_, "expression"), (_, "notes"): return true
        default: return false
        }
    }

    /// Others send a 0 there. But nothing is over as soon as it begins, and no picture is 0 pixels wide: these say nothing either.
    static func isNone(_ v: JSON, _ a: Arg, of op: Op) -> Bool {
        guard !a.required, Read.number(v)?.value == 0 || v.text?.range(of: #"^\s*0[0:.]*\s*$"#, options: .regularExpression) != nil else { return false }
        switch a.name {
        case "duration", "end", "out", "width", "height", "fps", "max_mb", "bpm", "count", "every", "words", "loudness": return true
        // (Moving to 0 is moving to the start, and 0 % of a look is a look turned down.)
        case "to": return a.kind == .time && !["move", "duplicate"].contains(op.name)
        case "size": return op.name == "add_text"
        case "scale": return op.name == "add_title"
        case "speed": return op.name == "add_clip"
        case "amount": return ["apply_motion", "duck_music"].contains(op.name)
        default: return false
        }
    }

    /// Whether a project is named. An empty name is none.
    static func project(in args: [String: JSON]) -> Bool { args.contains { ["project", "projectid", "projectname"].contains(Easing.key($0)) && ![.null, "", "null"].contains($1) } }
    /// What it is called there.
    static func named(in args: [String: JSON]) -> String? { args.first { project(in: [$0.key: $0.value]) }?.value.text }

    // MARK: Missing

    /// What a clip has to be or to have for some commands, and how it is said when none is or has it.
    private static let needs: [(ops: Set<String>, words: String, fits: (Clip, Project) -> Bool)] = [
        (["ungroup"], "is a group", { k, _ in k.kind == .comp && Timeline.isPlain(k) }),
        (["detach_audio"], "is a video with sound", { k, p in k.kind == .video && p.item(k.media)?.hasAudio ?? false }),
        (["freeze_frame"], "is a video", { k, _ in k.kind == .video || k.kind == .comp }),
        (["track"], "is a video", { k, _ in k.kind == .video }),
        (["slip", "reverse", "speed_ramp"], "is a video or a sound", { k, _ in k.kind.hasSourceTime }),
        (["duck_music"], "is a sound", { k, _ in k.kind == .audio }),
        (["remove_silence", "match_loudness"], "has sound", { k, _ in k.kind.hasAudio }),
        (["replace_media"], "shows a file", { k, _ in [.video, .image, .audio].contains(k.kind) }),
        (["ease", "clear_animation"], "has keyframes", { k, _ in moving(k) != nil }),
        (["rove"], "has a way of three keyframes", { k, _ in k.prop("position").keys.count > 2 }),
        (["bake_expression"], "has an expression", { k, _ in k.props.contains { $0.value.expression != nil } }),
        (["set_effect", "remove_effect", "copy_effects"], "has an effect", { k, _ in !k.effects.isEmpty }),
        (["reorder_effects"], "has more than one effect", { k, _ in k.effects.count > 1 }),
        (["set_mask", "remove_mask"], "has a mask", { k, _ in !k.masks.isEmpty }),
        (["remove_transition"], "has a transition", { k, _ in k.transitionIn != nil || k.transitionOut != nil }),
    ]

    /// What some commands can't do without though each of it can be left out: one of these, and what the example takes when there is none.
    private static let either: [String: (one: [String], say: [String])] = [
        "animate": (["from", "to", "keyframes"], ["from", "to"]), "ease": (["ease", "influence", "speed"], ["ease"]),
        "set_effect": (["settings", "preset", "enabled", "mask", "called"], ["settings"]), "add_markers": (["at", "markers"], ["at"]),
    ]

    /// A property of a clip that has keyframes.
    private static func moving(_ k: Clip) -> String? { k.props.filter { $0.value.keys.count > 1 && $0.key != "timeRemap" }.keys.sorted().first }

    /// The call as it would be right, to copy: small models copy an example as it stands, so what it names has to be there. What was given stays, and
    /// only what is missing is taken from the command's own example, a clip and a file of this project instead of those in it. An error in words
    /// when there is nothing that fits.
    static func example(_ op: Op, _ given: [String: JSON], _ f: Finder?) throws -> String {
        let usual = op.example.object ?? [:], needed = op.args.filter(\.required).map(\.name)
        var args = given.filter { $0.key != "project" }
        // With nothing beyond what is needed, the example's own rest shows what else there is to say.
        let more = usual.keys.filter { !needed.contains($0) && $0 != "project" }
        guard let f else { return op.written(.object(usual.filter { needed.contains($0.key) || !more.contains { args[$0] != nil } }.merging(args) { $1 }), project: given["project"]) }
        let p = f.project
        func isClip(_ a: Arg) -> Bool { a.kind == .clip || a.kind == .clips || op.name == "set_matte" && a.name == "by" }
        // A clip or a file that isn't there is as good as none.
        for a in op.args { if let v = args[a.name], isClip(a) ? (try? f.clips(v)) == nil : a.kind == .media && (try? f.media(v)) == nil && !(v.text ?? "").contains("/") { args[a.name] = nil } }
        let bare = !more.contains { args[$0] != nil }, also = either[op.name].flatMap { e in e.one.contains { args[$0] != nil } ? nil : e.say } ?? []
        let want = op.args.filter { args[$0.name] == nil && ($0.required || also.contains($0.name) || bare && usual[$0.name] != nil) }
        // What people locked stays out of it.
        let c = f.comp, free = c.clips.filter { !$0.locked && !c.lane($0.lane).locked && !Timeline.isGap($0) }.sorted { ($0.lane == 0 ? 0 : 1, $0.start) < ($1.lane == 0 ? 0 : 1, $1.start) }
        let need = needs.first { $0.ops.contains(op.name) }, seen = [.motion, .effects, .transitions].contains(op.group)
        // The clip it is about, and others that it names: where the effects go to, whose shape is used, what it comes after.
        let all = op.args.filter(isClip), main = all.first, others = Set(all.dropFirst().compactMap { args[$0.name] }.flatMap { (try? f.clips($0)) ?? [] }.map(\.id))
        var on = main.flatMap { args[$0.name] }.flatMap { try? f.clips($0) }?.first
        if let k = on, let need, main?.required ?? false, !need.fits(k, p) { throw CommandError("\(k.label) isn't one that \(need.words). \(f.roster())") }
        for a in want where isClip(a) {
            if a.name == main?.name {
                if ["delete_clips"].contains(op.name) { throw CommandError(f.roster()) }
                let wish = args["effect"]?.text.map(Easing.key), way = need == nil ? nil : args["property"]?.text, item = args["media"].flatMap { try? f.media($0) }?.first
                let fit = free.filter { k in !others.contains(k.id) && (need?.fits(k, p) ?? (!seen || k.kind.isVisual)) && item.map { ($0.kind == .audio) == (k.kind == .audio) } ?? true }
                // (What is to be set says which clip it can be: only a text has “text”.)
                let set = op.name == "set" ? args["set"]?.object?.keys.filter { n in fit.contains { Finder.slot(n, $0, note: { _ in }) != nil } } ?? [] : []
                guard let k = fit.first(where: { k in !set.isEmpty && set.allSatisfy { Finder.slot($0, k, note: { _ in }) != nil } }) ?? fit.first(where: { k in wish.map { w in k.effects.contains { [$0.id, Easing.key($0.type)].contains(w) } } ?? way.map { k.prop($0).keys.count > 1 } ?? false }) ?? fit.first else {
                    throw CommandError(free.isEmpty ? f.roster() : "No clip here \(need?.words ?? "can be seen"). \(f.roster())")
                }
                on = k
                args[a.name] = .string(k.id)
            } else {
                guard let k = free.first(where: { $0.id != on?.id && $0.kind.isVisual }) else { if a.required { throw CommandError("There is no other clip that can be seen. \(f.roster())") }; continue }
                args[a.name] = .string(k.id)
            }
        }
        // A moment that is there: in the clip, or in the whole video.
        let moment = ["split", "freeze_frame", "track", "render_frame"].contains(op.name), long = on.flatMap { moment ? ($0.start, $0.end) : nil } ?? (0, c.duration)
        for a in want where !isClip(a) {
            let v = usual[a.name]
            switch (a.kind, a.name) {
            case (.files, _): throw CommandError(files)
            case (.file, _) where a.required: throw CommandError(paths)
            case (.media, _):
                let used = Set(p.comps.flatMap(\.clips).compactMap(\.media)), sound = op.name == "replace_media" ? on?.kind == .audio : ["cut_to_beat", "analyze_media"].contains(op.name)
                let list = p.media.filter { m in (sound || op.name == "replace_media" ? (m.kind == .audio) == sound : true) && !(op.name == "replace_media" && m.id == on?.media) }
                guard op.name != "remove_media", let m = list.first(where: { !used.contains($0.id) }) ?? list.first else { throw CommandError(f.stock()) }
                args[a.name] = .string(m.id)
            case (_, "at") where moment, (_, "from") where op.name == "delete_range", (_, "to") where op.name == "delete_range":
                guard c.duration > 0 else { throw CommandError(f.roster()) }
                let from = a.name == "to" ? args["from"]?.double ?? long.0 : long.0, to = a.name == "from" ? args["to"]?.double ?? long.1 : long.1, d = v?.double ?? 0
                args[a.name] = d > from && d < to ? v : .number(((from + (to - from) * (a.name == "from" ? 0.25 : 0.5)) * 10).rounded() / 10)
            case (_, "property"):
                // What moves already, what has an expression, or what a sound has.
                let own = on.flatMap { k in op.name == "bake_expression" ? k.props.filter { $0.value.expression != nil }.keys.sorted().first : ["ease", "clear_animation"].contains(op.name) ? moving(k) : k.kind == .audio ? "volume" : nil }
                args[a.name] = own.map { .string($0) } ?? v
            case (_, "from") where op.name == "animate", (_, "to") where op.name == "animate":
                // A place goes from the side to where it belongs, a color from one to another.
                let kind = on.flatMap { k in args["property"]?.text.flatMap { Finder.slot($0, k, note: { _ in })?.reading } }, start = a.name == "from"
                args[a.name] = kind?.kind == .color ? (start ? "black" : "white") : kind?.kind == .point && kind?.isLinked == false ? (start ? [-200, 0] : [0, 0]) : v
            case (_, "effect") where need != nil && on != nil: args[a.name] = .str(on?.effects.last?.id)
            case (_, "settings") where op.name == "set_effect":
                let e = on.flatMap { k in args["effect"]?.text.flatMap { Finder.effect($0, k) } ?? k.effects.last }, s = e.flatMap { EffectRegistry.shared[$0.type] }?.params.first { $0.kind == .number }
                if let s { args[a.name] = .object([s.id: .number(s.def.number)]) } else { args["enabled"] = true }
            case (_, "settings") where args["effect"] != usual["effect"]:
                // Another effect has settings of its own. (“Zoom in” is none, so it has no settings.)
                let s = args["effect"]?.text.flatMap { Words.known($0, [.filter, .audio]) }?.params.first { $0.kind == .number }
                if let s { args[a.name] = .object([s.id: .number(s.def.number)]) }
            case (_, "markers") where op.name == "remove_markers":
                guard let m = c.markers.first else { throw CommandError("There are no markers here.") }
                args[a.name] = c.markers.contains { $0.kind == .beat } ? v : .string(m.id)
            default: args[a.name] = v
            }
        }
        // A picture, or a file that is over before that, is meant as a whole.
        if given["in"] == nil, given["duration"] == nil, let a = args["in"]?.double, let d = args["duration"]?.double, let m = args["media"].flatMap({ try? f.media($0) })?.first, m.kind == .image || m.duration < a + d { args["in"] = nil; args["duration"] = nil }
        return op.written(.object(args), project: .string(p.id))
    }

    // MARK: Paths

    /// In words: small models took a path in an example for a real one and went on with it, or made up another one like it.
    static let paths = "Only a path you were given leads to a file, never one that is made up. Were you given none, ask for it."

    /// Where files are to come from. Some jobs need none, and models begin with them all the same. Told only to ask for paths they stop there and ask,
    /// told first about a background they make one instead of the person's clips.
    static let files = "Send the full paths you were given, never one that is made up. If the person speaks of files and gave no paths, ask for them. If the job needs no files, leave this out: add_generator makes a background, add_title shows words."

    /// The same for what a title says: "<your words>", as our examples write it. (A tag like "<h1>" may well be what it is to say.)
    static func words(_ list: [String]) throws {
        guard let s = list.first(where: { $0.range(of: #"^\s*<\p{L}[\p{L}'’]*( [\p{L}'’]+)+>\s*$"#, options: .regularExpression) != nil }) else { return }
        throw CommandError("“\(s.trimmingCharacters(in: .whitespacesAndNewlines))” only stands for what it should say. Send the words themselves.")
    }

    /// What is said to "<path of a video>", as our examples write it, and to "/path/to/video.mp4", as others do.
    static func stands(_ path: String) -> String? {
        let s = path.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("<") && s.hasSuffix(">") || s.range(of: "^(file://)?/?(full/|your/)?path/(to|of)/", options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return "“\(s)” only stands for a path. \(paths)"
    }
}
