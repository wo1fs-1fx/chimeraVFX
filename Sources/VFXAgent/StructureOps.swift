import Foundation
import VFXCore
import VFXRender

extension Op {
    static let structureOps: [Op] = [
        Op("add_markers", .structure, .changes, "Marks moments on the timeline, to find them again (\"at\": \"Chorus\") or as chapters", [
            Arg("at", .value, "Time, or several like \"4, 8, 12.5\"", aliases: ["time", "times", "t", "start"]), Arg("name", .text, "What happens there", aliases: ["title", "label", "text"]),
            Arg("kind", .choice(Marker.Kind.allCases.map(\.rawValue)), "marker without it", aliases: ["type"]), Arg("color", .text, "Its color: \(Palette.names.prefix(6).joined(separator: ", "))…"),
            Arg("markers", .list, "Or many: {\"time\": 4, \"name\": \"Chorus\"} for each", aliases: ["list", "items"]), .comp,
        ], aliases: ["add_marker", "marker", "set_marker", "mark"], order: ["at", "name"], example: ["at": 12, "name": "Chorus"], run: Structure.mark),
        Op("remove_markers", .structure, .changes, "Takes markers off the timeline", [
            .need("markers", .text, "Names or ids, \"beats\", \"markers\" or \"all\"", aliases: ["marker", "name", "id", "ids", "which", "kind"]), .comp,
        ], aliases: ["delete_markers", "remove_marker", "delete_marker", "clear_markers"], order: ["markers"], example: ["markers": "beats"], run: Structure.unmark),
        Op("add_captions", .structure, .changes, "Puts subtitles on the video, from an SRT or VTT file, its text, a list, or from what is said in it. Text properties can be given", [
            Arg("captions", .value, "Path of a .srt or .vtt file, its content, or a list of {\"start\": 0, \"end\": 1.8, \"text\": \"…\"}. Without it what is said is written down, on this Mac", aliases: ["file", "srt", "vtt", "text", "subtitles", "path", "items", "lines", "list"]),
            Arg("style", .text, "A caption design: Word Pop, Boxed Captions, Karaoke or Plain Subtitle; a plain box without it", aliases: ["title", "preset", "design", "template"]),
            Arg("words", .integer, "At most so many words at a time: 3 or 4 for shorts", aliases: ["max_words", "words_per_caption"]),
            Arg("clip", .clips, "Whose words are written down; all on the main lane without it", aliases: ["clips", "ids", "target", "voice"]),
            Arg("language", .text, "That is spoken, like \"en-US\" or \"de\"; that of the Mac without it", aliases: ["lang", "locale"]),
            Arg("offset", .time, "Seconds all of them come later", aliases: ["shift", "delay", "start"]), Arg("replace", .flag, "Removes the captions that were added before", aliases: ["overwrite"]), .comp,
        ], aliases: ["add_subtitles", "captions", "subtitles", "import_srt", "import_captions", "add_caption", "add_subtitle"], order: ["captions"], example: ["captions": [["start": 0, "end": 1.8, "text": "This is Rome"], ["start": 1.8, "end": 4, "text": "in the summer of 1962"]]], reading: { given, rest in
            // A single one: {"text": "This is Rome", "start": 1, "end": 3}.
            guard let j = given["captions"].map({ Call.unpacked($0) }) else { return }
            if j.object != nil { given["captions"] = .array([j]); return }
            guard let t = j.text, !t.contains("-->"), !t.contains("\n"), !t.hasPrefix("/"), !t.hasPrefix("~") else { return }
            var one: [String: JSON] = ["text": j]
            for k in rest.keys where ["starttime", "at", "time", "from", "begin", "end", "endtime", "to", "until", "duration", "length"].contains(Easing.key(k)) { one[["end", "endtime", "to", "until"].contains(Easing.key(k)) ? "end" : ["duration", "length"].contains(Easing.key(k)) ? "duration" : "start"] = rest.removeValue(forKey: k) }
            if one["start"] == nil, let o = given["offset"] { (one["start"], given["offset"]) = (o, nil) }
            if one.count > 1 { given["captions"] = .array([.object(one)]) }
        }, run: Structure.captions),
        Op("remove_silence", .structure, .changes, "For videos in which somebody talks: cuts the pauses out (jump cuts), on all lanes. Music under it stays whole. To remove music: delete_clips", [
            Arg("clip", .clips, "Whose pauses; everybody who talks without it", aliases: ["clips", "id", "ids", "target"]),
            Arg("threshold", .number, "What counts as silence, in dB, like -38 (-30 cuts more)", aliases: ["level", "db"]), Arg("minimum", .time, "Shortest pause to cut; 0.5 seconds without it", aliases: ["min", "min_duration", "min_silence"]),
            Arg("padding", .time, "Quiet that stays around the words; 0.12 seconds without it", aliases: ["margin", "pad"]), Arg("keep", .clips, "Clips that stay whole, like the music"), .comp,
        ], aliases: ["cut_silence", "jump_cut", "jump_cuts", "delete_silence", "tighten"], order: ["clip"], example: ["clip": "c1"], run: Structure.silence),
        Op("cut_to_beat", .structure, .changes, "Makes a whole montage in one go: photos and videos cut to the beat of a song, with their best moments", [
            Arg("media", .media, "What it shows, in this order; all of the project's files without it", aliases: ["clips", "files", "videos", "images", "items", "sources"]),
            Arg("music", .media, "The song: media id, name or path; the one in the project without it", aliases: ["song", "audio", "track", "soundtrack"]),
            Arg("duration", .time, "Seconds; fitting the material without it", aliases: ["length"]), Arg("beats", .text, "How many beats each shot lasts; without it that follows the energy of the song", aliases: ["beats_per_cut", "rhythm", "cuts", "cut_every", "cut_on", "beats_per_shot", "beat_interval", "interval", "pace"]),
            Arg("music_start", .text, "Second of the song to start at; the best part without it", aliases: ["from", "music_from", "music_in"]), Arg("transition", .text, "At every cut, like \"glitch\"; plain cuts on the beat without it", aliases: ["transitions"]),
            Arg("transition_every", .text, "2: only at every second cut", aliases: ["transition_at", "transition_cuts", "transition_interval", "transition_step", "every_nth_cut", "transition_each"]),
            Arg("motion", .text, "Movement of every shot (list_effects: motions); slow zooms and small hits without it, \"none\" for still", aliases: ["animation"]), Arg("look", .value, "A ChimeraFX look over all of it", aliases: ["grade"]),
            Arg("fit", .choice(["crop", "blur"]), "Shots of another shape than the frame: crop fills it, blur shows all of the shot over a blurred copy. Without it they are cropped when little is lost", aliases: ["fill"]),
            Arg("speed", .value, "How fast the videos play, like 0.5 for slow motion", aliases: ["rate"]),
            Arg("keep_sound", .flag, "Keeps the sound of the videos under the music", aliases: ["original_audio", "keep_audio"]), Arg("replace", .flag, "Clears the main lane", aliases: ["clear", "overwrite"]),
        ], aliases: ["montage", "beat_montage", "make_montage", "create_montage", "add_montage", "beat_sync", "sync_to_beat", "beat_cut"], order: ["music"], example: ["music": "song.mp3", "duration": 30], reading: { given, rest in
            // “Style”, “mood” and “effect” are what lies over all of it when they have the name of a look or an effect.
            if given["look"] == nil, let k = rest.keys.sorted().first(where: { ["style", "mood", "vibe", "theme", "effect", "filter"].contains(Easing.key($0)) }), let w = rest[k]?.text, MotionWords.meant(w).isEmpty, Words.look(w, asked: true) != nil || Effects.effect(for: w) != nil {
                given["look"] = rest.removeValue(forKey: k)
            }
            // Alone it is what “beats” was called before. Beside that it can only be meant as in add_transition: at every second cut.
            guard let k = rest.keys.first(where: { Easing.key($0) == "every" }), let v = rest[k] else { return }
            if given["beats"] == nil { given["beats"] = v; rest[k] = nil } else if given["transition"] != nil || given["beats"] == v {
                if given["beats"] != v { given["transition_every"] = given["transition_every"] ?? v }
                rest[k] = nil
            }
        }, run: Montage.make),
        Op("fit_media", .structure, .changes, "Fills the bars around clips of another shape: with a blurred copy, or by cropping", [
            Arg("clip", .clips, "Which ones; all that have bars without it", aliases: ["clips", "id", "ids", "target"]),
            Arg("style", .choice(["blur", "crop"]), "blur without it", aliases: ["mode", "how", "type"]), Arg("blur", .number, "How soft, in pixels", aliases: ["radius", "amount"]), .comp,
        ], aliases: ["blur_background", "blurred_background", "fill_frame", "fit_clips"], order: ["clip"], example: ["clip": "all"], reading: { given, rest in
            // With a time it isn't about bars: the picture gets soft for a while.
            guard rest.keys.contains(where: { ["start", "starttime", "at", "from", "end", "endtime", "to", "duration"].contains(Easing.key($0)) }), let op = Op.find("add_effect") else { return }
            var args = rest
            args["clip"] = given["clip"] ?? "all"
            args["effect"] = "gaussianBlur"
            if let b = given["blur"] { args["radius"] = b }
            throw Detour(op: op, args: args, note: "fit_media fills bars. To blur the picture itself for a while add_effect was used.")
        }, run: Structure.fit),
    ]
}

/// Commands for the shape of the whole video.
enum Structure {
    // MARK: Markers

    static func mark(_ call: Call) throws -> CommandResult {
        let kind = try call.choice("kind", Marker.Kind.allCases.map(\.rawValue), also: ["note": "marker", "task": "todo"]).flatMap(Marker.Kind.init) ?? .marker, name = try call.text("name") ?? ""
        let color = try call.text("color").flatMap { c -> String? in
            if let n = Palette.names.first(where: { Easing.key($0) == Easing.key(c) }) { return n }
            call.warn("Markers can be \(Palette.names.joined(separator: ", ")), not “\(c)”.")
            return nil
        }
        guard call.has("at") || call.has("markers") else { throw CommandError("Say when: “at”, or a list in “markers”. \(call.example())") }
        let made: [Marker] = try call.edit { p in
            let f = try call.finder(p).here()
            var out: [Marker] = []
            func add(_ j: JSON, _ n: String, _ k: Marker.Kind) throws {
                let t = try f.time(j, "at")
                guard t >= 0 else { throw CommandError("A marker can't be before the start.") }
                out.append(Marker(id: p.newID("m"), t: t.tidy, name: n, kind: k, color: color))
            }
            for m in call["markers"].map(Read.several) ?? [] {
                let bare: JSON? = m.object == nil ? m : .none
                guard let t = m.field("time", "at", "t", "start", "start_time", "timestamp", "position") ?? bare else { throw CommandError("Every marker needs a “time”, like {\"time\": 4, \"name\": \"Chorus\"}.") }
                try add(t, m.field("name", "text", "title", "label")?.text ?? name, m["kind"]?.text.flatMap { Marker.Kind(rawValue: $0.lowercased()) } ?? kind)
            }
            if let j = call["at"] {
                let list = Read.several(j)
                for (i, x) in list.enumerated() { try add(x, list.count > 1 && !name.isEmpty ? "\(name) \(i + 1)" : name, kind) }
            }
            guard !out.isEmpty else { throw CommandError("There is no time in \(Read.quoted(call["markers"] ?? call["at"] ?? .null)), so nothing was marked. \(call.example(without: "at", "markers"))") }
            if let t = out.map(\.t).max(), t > f.comp.duration + f.comp.frame { call.warn("\(Editing.called(f.comp, p)) ends at \(Show.time(f.comp.duration)), so \(Show.time(t)) is after its end.") }
            p.edit(f.comp.id) { c in c.markers += out; c.markers.sort { $0.t < $1.t } }
            return (out, out.count == 1 ? "Add a marker" : "Add \(out.count) markers")
        }
        return CommandResult("Added \(made.prefix(20).map { "\($0.id)\($0.name.isEmpty ? "" : " “\($0.name)”") at \(Show.time($0.t))" }.joined(separator: ", "))\(made.count > 20 ? " and \(made.count - 20) more" : "").", data: ["marker": .str(made.first?.id), "markers": .list(made.map(\.id))])
    }

    static func unmark(_ call: Call) throws -> CommandResult {
        let words = try call.names("markers")
        let (n, left): (Int, Int) = try call.edit { p in
            let f = try call.finder(p), all = f.comp.markers
            guard !all.isEmpty else { throw CommandError("There are no markers.") }
            var gone: Set<ID> = []
            for w in words {
                let k = Easing.key(w)
                let hit = all.filter { m in
                    switch k {
                    case "all", "everything": return true
                    case "beats", "beat": return m.kind == .beat
                    case "markers", "marker": return m.kind == .marker
                    case "chapters", "chapter": return m.kind == .chapter
                    case "todos", "todo": return m.kind == .todo
                    default: return m.id == w || (!m.name.isEmpty && Easing.key(m.name) == k)
                    }
                }
                let at = hit.isEmpty ? TimeText.read(.string(w), rate: f.comp.rate, length: f.comp.duration).map { t in all.filter { abs($0.t - t) < f.comp.frame } } ?? [] : hit
                guard !at.isEmpty else { throw CommandError("There is no marker “\(w)”. There are: \(all.prefix(20).map { "\($0.id)\($0.name.isEmpty ? "" : " “\($0.name)”") at \(Show.time($0.t))" }.joined(separator: ", "))\(all.count > 20 ? "…" : "").") }
                gone.formUnion(at.map(\.id))
            }
            p.edit(f.comp.id) { $0.markers.removeAll { gone.contains($0.id) } }
            return ((gone.count, all.count - gone.count), "Remove \(Read.count(gone.count, "marker"))")
        }
        return CommandResult("Removed \(Read.count(n, "marker"))\(left > 0 ? "; \(left) stay" : "").")
    }

    // MARK: Captions

    /// The mark on clips that came from add_captions, so they can be found again.
    static let note = "caption"

    /// Whoever has the words, but not when they are said.
    private static let untimed = " When they are said: without “captions” they are written down with their times, and analyze_media with “find”: “silence” tells where the pauses are."

    /// ["/…/words.srt"], [/…/words.srt] and "\"/…/words.srt\"" are all that one file.
    private static func unwrapped(_ j: JSON) -> JSON {
        guard let s = j.text ?? j.array.flatMap({ $0.count == 1 ? $0[0].text : nil }), !s.contains("-->") else { return j }
        let path = s.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"'[]"))
        return path.hasPrefix("/") || path.hasPrefix("~") ? .string(path) : j
    }

    /// Captions from a file, its text, or a list.
    private static func read(_ given: JSON, _ f: Finder) throws -> [Captions.Cue] {
        let j = unwrapped(given)
        if let a = j.array {
            return try a.enumerated().map { i, c in
                let t = (c.field("text", "caption", "content", "line", "sentence", "word")?.text ?? c.array?.last?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), stamp = c.field("timestamp", "timestamps", "time", "times")?.array
                func start(_ j: JSON) -> JSON? { j.field("start", "start_time", "from", "begin", "at") ?? j.field("timestamp", "timestamps", "time", "times").flatMap { $0.array?.first ?? $0 } ?? j.array?.first }
                guard let s = start(c), !t.isEmpty else { throw CommandError("Caption \(i + 1) needs “start”, “end” and “text”: {\"start\": 0, \"end\": 1.8, \"text\": \"…\"}.\(t.isEmpty ? "" : untimed)") }
                let from = try f.time(s, "start"), e: JSON? = c.field("end", "end_time", "to", "until") ?? (stamp?.count == 2 ? stamp?.last : c.array?.count == 3 ? c.array?[1] : .none)
                // Without an end it stays until the next one, or as long as it takes to read.
                let next: Double? = i + 1 < a.count ? try start(a[i + 1]).map { try f.time($0, "start") } : nil
                let usual: Double = from + 1 + Double(t.count) / 15, long: Double? = try c.field("duration", "length").map { try f.time($0, "duration") }
                let end: Double = try e.map { try f.time($0, "end") } ?? long.map { from + $0 } ?? min(next ?? usual, usual)
                guard end > from else { throw CommandError("Caption \(i + 1) (“\(t.prefix(30))”) ends before it starts.") }
                return Captions.Cue(start: from, end: end, text: Read.plain(t))
            }.sorted { $0.start < $1.start }
        }
        guard let s = j.text else { throw CommandError("“captions” is a path, the text of an SRT or VTT file, or a list.") }
        if s.contains("-->") { return try Captions(s.contains("\n") ? s : Read.plain(s)).cues }
        // Several lines are what the captions say. When, only who wrote them can tell.
        let lines = s.replacingOccurrences(of: "\\n", with: "\n").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.count > 1, !s.contains("{") { throw CommandError("These are \(lines.count) lines without their times. Send a list with an entry for each of them and the seconds it is shown from and to, like {\"start\": 0, \"end\": 2, \"text\": \"\(lines[0])\"}.") }
        let path = (Tools.plain(s) as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { throw CommandError("“captions” can be the full path of a .srt or .vtt file, its text, or a list of {\"start\", \"end\", \"text\"}. “\(s.prefix(60))” is none of these.\(untimed)") }
        return try Files.patiently("“\((path as NSString).lastPathComponent)”") { try Captions(contentsOf: URL(fileURLWithPath: path)).cues }
    }

    /// Captions written down from what is said on the timeline: by the clips that are named, or by whoever speaks.
    private static func spoken(_ call: Call, _ f: Finder, _ p: inout Project) throws -> [Captions.Cue] {
        let named = call.has("clip"), clips = try named ? f.editable() : f.comp.clips, all = Speech.voices(clips, p)
        // Nobody wants to read the words of the song under a voice, or what is heard behind it. When nobody speaks, a song is what is meant.
        let talk = named ? [] : Speech.speakers(all, in: f.comp, &p, call), list = talk.isEmpty ? all : talk, before = named ? 0 : 0.4
        let alone = named ? all.isEmpty : talk.isEmpty
        if let way = Speech.elsewhere(clips, in: f.comp, &p, call, named: named, alone: alone, "write down what is said") {
            if alone { throw CommandError("\(way) Or give the “captions” as a file or a list.") }
            call.warn(way)
        }
        guard !list.isEmpty else { throw CommandError("\(!named && clips.contains { p.isHeard($0, in: f.comp) } ? "Nobody talks in this video" : named ? "\(Finder.some(clips)) can't be heard" : "Nothing on the timeline can be heard"), so there is nothing to write down. Or give the “captions” as a file or a list.") }
        let items = Dictionary(list.compactMap { k in p.item(k.media).map { ($0.id, $0) } }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.id < $1.id }
        var said: [ID: [Captions.Word]] = [:]
        for (i, m) in items.enumerated() {
            call.progress(before + (1 - before) * Double(i) / Double(items.count), "Writing down what is said in \(m.name)")
            said[m.id] = try Speech.words(in: m, call, p.id)
        }
        let words = Speech.words(on: list, said), tall = f.comp.height > f.comp.width
        guard !words.isEmpty else { throw CommandError("No words could be understood in \(Finder.some(list)).\(call.has("language") ? "" : " “language” says which language it is, like \"de\".")") }
        return Captions(words: words, line: tall ? 22 : 38, longest: tall ? 4 : 6).cues
    }

    /// Where plain captions are: at the bottom, in upright videos above the buttons of the apps.
    static func place(_ frame: Vec2) -> Vec2 { Vec2(0, (frame.y * (frame.y > frame.x ? 0.2 : 0.39)).rounded()) }

    static func captions(_ call: Call) throws -> CommandResult {
        // A file is read before the change; nothing slow happens inside.
        let before = try call.finder(try call.project()), words = try call.integer("words", 1...50), style = try call.text("style"), replace = try call.flag("replace") ?? false
        // Nothing, or a word for it, means what is said.
        let project = before.project, given: String? = call.has("captions") ? call["captions"]?.text.map(Easing.key) : "auto"
        let heard = given.map { ["", "auto", "automatic", "speech", "voice", "spoken", "generate", "transcribe", "true"].contains($0) } ?? false
        var known = project, list = try heard ? spoken(call, before, &known) : read(call["captions"] ?? .null, before)
        guard !list.isEmpty else { throw CommandError("There are no captions in it. SRT looks like this:\n1\n00:00:01,000 --> 00:00:03,500\nHello there") }
        if let n = words { list = list.flatMap { $0.split(words: n) } }
        if let j = call["offset"] {
            guard let d = TimeText.read(j, rate: before.comp.rate, length: before.comp.duration) else { throw CommandError("“offset” is a number of seconds, not \(Read.quoted(j)).") }
            for i in list.indices { list[i].start += d; list[i].end += d }
        }
        let count = list.count
        list = list.filter { $0.end > 0 }
        if list.count < count { call.warn("\(Read.count(count - list.count, "caption")) would end before the start of the video and \(count - list.count == 1 ? "was" : "were") left out.") }
        for i in list.indices { list[i].start = max(0, list[i].start) }
        // Of those that begin together all but the last would be gone after a frame.
        let single = list.count
        list = list.reduce(into: []) { all, t in
            guard let i = all.indices.last, abs(t.start - all[i].start) < before.comp.frame else { all.append(t); return }
            if !all[i].text.components(separatedBy: "\n").contains(t.text) { all[i].text += "\n" + t.text }
            all[i].end = max(all[i].end, t.end)
        }
        if list.count < single { call.warn("Captions that begin at the same moment are the lines of one caption, and the same words are there once.") }
        if zip(list, list.dropFirst()).contains(where: { $0.end - $1.start > 0.2 }) { call.warn("Captions are shown one at a time: one that was to stay longer ends where the next one begins.") }
        for i in list.indices.dropLast() { list[i].end = min(list[i].end, max(list[i].start + 0.05, list[i + 1].start)) }
        // Sent once more, or with some more at the end: each of them is on screen once.
        let shown = replace ? [] : before.comp.clips.filter { $0.kind == .text && $0.notes == note && $0.enabled && !before.comp.lane($0.lane).hidden }, frame = before.comp.frame
        func there(_ t: Captions.Cue) -> Clip? { shown.first { abs($0.start - t.start) < frame && abs($0.end - max(t.end, t.start + frame)) < frame * 1.5 && Easing.key($0.prop("text").value.text) == Easing.key(t.text) } }
        let twice = list.compactMap(there)
        if !twice.isEmpty {
            if twice.count == list.count {
                let look = Dictionary(call.takeRest { Finder.slot($0, twice[0], note: { _ in }) != nil }.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
                let set = look.isEmpty ? "" : " To change how \(twice.count == 1 ? "it looks" : "they look"): \(Show.call("set", ["project": .string(project.id), "clip": .string(twice.map(\.id).joined(separator: ", ")), "set": .object(look)]))."
                return CommandResult("Nothing was added: \(twice.count == 1 ? "this caption is" : "these captions are") there already, \(Show.ids(twice.map(\.id))).\(set)\(style == nil ? "" : " For another design send this call again with \"replace\": true.")", data: ["clip": .str(twice.first?.id), "clips": .list(twice.map(\.id)), "captions": 0])
            }
            list = list.filter { there($0) == nil }
            call.warn("\(Show.ids(twice.map(\.id))) \(twice.count == 1 ? "is" : "are") there already, with the same words at the same time, so only the rest was added.")
        }
        let all = PresetRegistry.shared.titles
        let plain = style.map { ["plain", "none", "box", "simple", "default"].contains(Easing.key($0)) } ?? true
        let title: TitlePreset? = try plain ? nil : style.map { s in
            guard let t = Words.caption(s) else {
                throw CommandError(all.isEmpty ? "There are no caption designs in this version. Leave “style” out for plain ones and set size, color or position instead." : "There is no caption design “\(s)”. There are: \(all.filter { $0.group == .caption }.map(\.name).joined(separator: ", ")).")
            }
            return t
        }
        let more = call.takeRest()
        let (ids, comp, new, gone): ([ID], ID, Project, Int) = try call.edit { p in
            Speech.remember(known, in: &p)
            // (Their times can be those of a clip in a group.)
            let at = before.comp.id, had = replace ? p.comp(at)?.clips.filter { $0.notes == note } ?? [] : [], old = Set(had.map(\.id)), gone = old.count
            if let c = p.comp(at), case let shut = had.filter(c.isLocked), !shut.isEmpty { _ = try Finder(project: p, comp: c, open: call.open, call: call).unlocked(shut) }
            if gone > 0 { Timeline.remove(old, comp: at, in: &p) }
            guard let c = p.comp(at), let first = list.first, let last = list.last else { return (([], at, p, gone), "") }
            let tall = c.height > c.width, unit = min(c.size.x, c.size.y) / 1080
            var lane = Edits.front(first.start, last.end, p, c)
            while !Timeline.isFree(lane, first.start, last.end, in: c) || c.lane(lane).locked || c.lane(lane).hidden { lane += 1 }
            var ids: [ID] = [], each: [[ID]] = []
            for t in list {
                let start = c.snapToFrame(t.start), d = max(c.frame, c.snapToFrame(t.end) - start)
                if let title {
                    let made = try Adding.build(title, [t.text], start: start, duration: d, color: nil, lane: lane, c.id, in: &p)
                    for id in made { Edits.change(id, c.id, in: &p) { $0.notes = note } }
                    ids += made
                    each.append(made)
                    continue
                }
                var k = Clip(id: p.newID("c"), kind: .text, name: Clip.title(saying: t.text), lane: lane, start: start, duration: d)
                k.notes = note
                k.props["text"] = Prop(.text(t.text))
                k.props["size"] = Prop(.number((tall ? 66 : 50) * unit))
                k.props["wrap"] = Prop(.number((c.size.x * (tall ? 0.84 : 0.72)).rounded()))
                k.props["position"] = Prop(.point(place(c.size)))
                k.props["boxColor"] = Prop(.color(RGBA(0, 0, 0, 0.7)))
                k.props["boxPadding"] = Prop(.number((14 * unit).rounded()))
                k.props["boxRound"] = Prop(.number((10 * unit).rounded()))
                k.props["boxPerLine"] = Prop(.bool(true))
                p.edit(c.id) { $0.clips.append(k) }
                ids.append(k.id)
                each.append([k.id])
            }
            if !more.isEmpty { try Setter(call: call, comp: c.id).apply(more, to: ids.filter { p.comp(c.id)?.clip($0)?.kind == .text }, lenient: true, in: &p) }
            if !more.contains(where: { ["position", "pos", "xy", "location", "place", "x", "y"].contains(Easing.key($0.name)) }) { Titles.dodge(captions: each, c.id, call, in: &p) }
            return ((ids, c.id, p, gone), "Add \(Read.count(list.count, "caption"))")
        }
        let c = new.comp(comp), end = c.map(Edits.pictureEnd) ?? 0
        if let l = list.last, end > 0, l.start >= end { call.warn("The last captions start after the picture ends (\(Show.time(end))).") }
        if let c, let k = ids.first.flatMap({ c.clip($0) }) { Check.place(k, new, c).forEach(call.warn) }
        guard let a = list.first, let z = list.last else { return CommandResult("There was nothing to add.") }
        let lane = c?.clip(ids.first ?? "").map { Show.lane($0.lane) } ?? ""
        // At the same time as others: the words were corrected, or they are in a second language.
        let old = shown.filter { k in !twice.contains { abs($0.start - k.start) < frame && abs($0.end - k.end) < frame } && list.contains { $0.start < k.end - frame && $0.end > k.start + frame } }
        if !old.isEmpty { call.warn("\(Finder.some(old)) \(old.count == 1 ? "is an earlier caption" : "are earlier captions") at the same time. To take \(old.count == 1 ? "it" : "them") out: \(Show.call("delete_clips", ["project": .string(project.id), "clip": .string(old.map(\.id).joined(separator: ", "))])).") }
        return CommandResult("\(gone > 0 ? "Took \(Read.count(gone, "earlier caption")) out and added" : "Added") \(Read.count(list.count, "caption")) from \(Show.time(a.start)) to \(Show.time(z.end)) on \(lane): \(Show.ids(ids)). Restyle all of them at once with set (\"clip\": \"captions\").", data: ["clip": .str(ids.first), "clips": .list(ids), "captions": .num(list.count)])
    }

    // MARK: Silence

    /// The quiet stretches of clips on the timeline: where none of them has anything to say.
    static func quiet(_ clips: [(clip: Clip, silent: [ClosedRange<Double>])], padding: Double, minimum: Double, _ c: Comp) -> [(Double, Double)] {
        var loud: [(Double, Double)] = []
        for (k, silent) in clips {
            func at(_ s: Double) -> Double { k.reversed ? k.end - (s - k.sourceIn) / k.speed : k.start + (s - k.sourceIn) / k.speed }
            var t = k.start
            let off = silent.map { r -> (Double, Double) in let a = at(r.lowerBound), b = at(r.upperBound); return (min(a, b), max(a, b)) }.sorted { $0.0 < $1.0 }
            for (a, b) in off where b > k.start && a < k.end {
                // A little air stays around the words, but not at the very start and end of the clip.
                let x = a <= k.start + 0.02 ? k.start : a + padding, y = b >= k.end - 0.02 ? k.end : b - padding
                guard y - x >= max(c.frame * 2, minimum - padding * 2 - 1e-6) else { continue }
                if x > t { loud.append((t, x)) }
                t = max(t, y)
            }
            if t < k.end { loud.append((t, k.end)) }
        }
        var out: [(Double, Double)] = []
        for span in merged(clips.map { ($0.clip.start, $0.clip.end) }) {
            var t = span.0
            for (a, b) in merged(loud) where b > span.0 && a < span.1 { if a > t + c.frame { out.append((t, a)) }; t = max(t, b) }
            if t < span.1 - c.frame { out.append((t, span.1)) }
        }
        return out.map { (c.snapToFrame($0.0), c.snapToFrame($0.1)) }.filter { $0.1 - $0.0 > c.frame * 1.5 }
    }

    private static func merged(_ r: [(Double, Double)]) -> [(Double, Double)] {
        r.sorted { $0.0 < $1.0 }.reduce(into: []) { a, x in if let l = a.last, x.0 <= l.1 + 1e-6 { a[a.count - 1].1 = max(l.1, x.1) } else { a.append(x) } }
    }

    /// What was put over a voice keeps to its words and gets shorter where they move together; cut like the voice, pictures would jump. Not so
    /// what was recorded with it: the same file, somebody who speaks in it, or one shot under all of it.
    private static func apart(from voices: [Clip], _ out: [(Double, Double)], _ c: Comp, _ p: Project) -> Set<ID> {
        let links = Set(voices.compactMap(\.link)), files = Set(voices.compactMap(\.media)), lanes = Set(voices.map(\.lane))
        let row = c.clips.filter { lanes.contains($0.lane) && $0.kind.hasAudio }, a = row.map(\.start).min() ?? 0, b = row.map(\.end).max() ?? 0
        return Set(c.clips.filter { k in
            guard out.contains(where: { $0.1 > k.start && $0.0 < k.end }), !voices.contains(where: { $0.id == k.id }) else { return false }
            guard k.kind.hasAudio else { return true }
            if k.link.map(links.contains) ?? false || k.media.map(files.contains) ?? false || min(b, k.end) - max(a, k.start) > (b - a) * 0.8 { return false }
            let inside = k.media.map { [$0] } ?? p.comp(k.comp).map { p.heardFiles($0.clips, in: $0) } ?? []
            return !inside.contains { p.item($0).map { $0.kind == .audio || $0.hasAudio ? Analysis.isSpoken($0, project: p.id) : false } ?? false }
        }.map(\.id))
    }

    /// Where a stretch of time was taken out: two clips that still meet keep the transition between them, and so does an end that is still one.
    static func mend(_ had: [TransitionWindow], _ comp: ID, in p: inout Project) {
        for w in had {
            let starts = w.to != nil
            guard let c = p.comp(comp), let k = c.clip(w.to ?? w.from), (starts ? k.transitionIn : k.transitionOut) == nil, case let o = Timeline.neighbor(k, after: !starts, in: c), o?.id == (starts ? w.from : nil), o?.transitionOut == nil else { continue }
            var t = w.transition
            t.duration = min(t.duration, k.duration, o?.duration ?? .infinity)
            Edits.change(k.id, comp, in: &p) { if starts { $0.transitionIn = t } else { $0.transitionOut = t } }
        }
    }

    static func silence(_ call: Call) throws -> CommandResult {
        let before = try call.project(), f = try call.finder(before), named = call.has("clip")
        // Whoever speaks is meant, wherever that lies. When nobody does, it is the sound of the main lane, or what a podcast has: nothing else.
        var known = before
        let main = Timeline.lane(0, of: f.comp), usual = main.isEmpty ? f.comp.clips.filter { $0.kind == .audio } : main, done = named ? 0 : 0.4
        let talk = named ? [] : Speech.speakers(Speech.voices(f.comp.clips, before), in: f.comp, &known, call), clips = try named ? f.editable() : (talk.isEmpty ? usual : talk)
        var list = Speech.voices(clips, before)
        let limit = try call.number("threshold"), alone = named || limit != nil ? list.isEmpty : talk.isEmpty
        if let way = Speech.elsewhere(named ? clips : f.comp.clips, in: f.comp, &known, call, named: named, alone: alone, "cut the pauses") {
            if alone { throw CommandError(way) }
            call.warn(way)
        }
        // (A group with music in it, for example: it is heard, and there is nothing to listen to in it.)
        if !named, list.isEmpty, case let all = Speech.voices(f.comp.clips, before), f.comp.clips.contains(where: { k in known.isHeard(k, in: f.comp) && !all.contains { $0.id == k.id } }) { return CommandResult("Nothing was cut: nobody talks in this video.", data: ["cuts": 0]) }
        guard !list.isEmpty else { throw CommandError(named ? "\(Finder.some(clips)) \(clips.count == 1 ? "has" : "have") no sound to listen to\(clips.contains(where: \.muted) ? " (muted)" : "")." : "There is no clip with sound on the main lane. Say which “clip” to listen to. \(f.roster())") }
        let threshold = limit.map { -abs($0) }, minimum = try call.time("minimum", f) ?? 0.5, padding = try call.time("padding", f) ?? 0.12
        let files = Dictionary(list.compactMap { k in before.item(k.media).map { ($0.id, $0) } }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.id < $1.id }
        var found: [ID: Speech.Pauses] = [:], notes: [String] = [], below: [String] = []
        for (i, m) in files.enumerated() {
            call.progress(done + (1 - done) * Double(i) / Double(files.count), "Listening to \(m.name)")
            if let threshold {
                let s = try Analysis.silences(m, project: before.id, threshold: threshold, minimum: minimum), all = s.contains { $0.upperBound - $0.lowerBound > m.duration * 0.98 }
                if all { below.append("“\(m.name)”") }
                found[m.id] = Speech.Pauses(silent: all ? [] : s)
            } else { found[m.id] = try Speech.pauses(in: m, before.id, minimum: minimum, talk: files.count > 1 && !named) }
            if let n = found[m.id]?.note { notes.append(" “\(m.name)” \(n).") }
        }
        if let threshold, !below.isEmpty { notes.append(" All of \(below.joined(separator: " and ")) is below \(Int(threshold)) dB, so nothing of it was cut: try \(Int(threshold) - 10), or leave “threshold” out.") }
        func silent(_ k: Clip) -> Bool { found[k.media ?? ""]?.talk == false }
        // Pictures between the talk aren't cut to pieces because they are quiet.
        var still = Speech.voices(usual, before).filter { k in !talk.isEmpty && !talk.contains { $0.id == k.id } }
        if !named, found.values.contains(where: { $0.talk == true }) { still += list.filter(silent); list.removeAll(where: silent) }
        // Music beds go on under the cuts instead of jumping with them. Not so what is listened to, and the sound of a picture: it stays in step with that.
        let voices = list, own = Timeline.together(Set(voices.map(\.id)), in: f.comp), asked = try f.kept(), kept = asked.subtracting(own)
        let beds = f.comp.clips.filter { k in
            kept.contains(k.id) || k.kind == .audio && !own.contains(k.id) && !voices.contains { $0.lane == k.lane } && (k.link == nil || !f.comp.clips.contains { $0.link == k.link && $0.kind != .audio }) && k.duration > min(10, f.comp.duration * 0.5)
        }
        if case let l = f.comp.clips.filter({ asked.contains($0.id) && own.contains($0.id) }), !l.isEmpty { notes.append(" “keep” was read without \(Finder.some(l)), which \(l.count == 1 ? "belongs" : "belong") to what is listened to.") }
        // A clip that is a pause from its start to its end has none in it: it would only be gone.
        func isMute(_ k: Clip) -> Bool { quiet([(clip: k, silent: found[k.media ?? ""]?.silent ?? [])], padding: padding, minimum: minimum, f.comp).contains { $0.1 - $0.0 > k.duration - f.comp.frame * 1.5 } }
        let keep = Set(beds.map(\.id)), spoken = Set(talk.map(\.id)), music = f.comp.clips.filter { $0.kind == .audio && before.item($0.media)?.isMusic ?? false && !spoken.contains($0.id) }
        // Nobody talks anywhere, and no clip was named: the quiet places of a landscape are no pauses. Of six seconds two were left, in two pieces.
        if !named, talk.isEmpty, threshold == nil, voices.allSatisfy(silent) {
            let quiets = voices.filter { !isMute($0) }.map { k in (clip: k, spans: quiet([(clip: k, silent: found[k.media ?? ""]?.silent ?? [])], padding: padding, minimum: minimum, f.comp)) }.filter { !$0.spans.isEmpty }
            let tell = quiets.first.map { q in " \(q.clip.label) has \(Read.count(q.spans.count, "quiet place")), \(Show.seconds(q.spans.reduce(0) { $0 + $1.1 - $1.0 })) in all. To cut \(q.spans.count == 1 ? "it" : "them") out anyway: \(Show.call("remove_silence", ["clip": .string(quiets.map(\.clip.id).joined(separator: ", "))]))." } ?? ""
            return CommandResult("Nothing was cut: nobody talks in this video.\(tell)\(music.first.map { " To take the music out: \(Show.call("delete_clips", ["clip": .string($0.id)]))." } ?? "")", data: ["cuts": 0])
        }
        if !voices.isEmpty, voices.allSatisfy(isMute) {
            let one = voices.count == 1, all = Finder.some(voices)
            return CommandResult(threshold.map { "Nothing was cut: all of \(all) is below \(Int($0)) dB. Try “threshold” \(Int($0) - 10), or leave it out." }
                ?? "Nothing was cut: \(all) \(one ? "is" : "are") a pause from start to end. To take \(one ? "it" : "them") out of the video: \(Show.call("delete_clips", ["clip": .string(voices.map(\.id).joined(separator: ", "))])).", data: ["cuts": 0])
        }
        func pauses(_ c: Comp) -> [(Double, Double)] {
            quiet(voices.compactMap { k in c.clip(k.id).map { (clip: $0, silent: found[$0.media ?? ""]?.silent ?? []) } }, padding: padding, minimum: minimum, c)
        }
        let whole = apart(from: voices, pauses(f.comp), f.comp, known).subtracting(keep)
        let (cuts, gone, old, comp, new): (Int, Double, Double, ID, Project) = try call.edit { p in
            let g = try call.finder(p), c = p.comp(f.comp.id) ?? g.comp
            let out = pauses(c)
            // With nothing to cut nothing else changes, either: the music keeps its length.
            guard !out.isEmpty else { return ((0, 0, c.duration, c.id, p), "Cut out no pauses") }
            Speech.remember(known, in: &p)
            let safe = Timeline.together(keep, in: c)
            if let shut = c.clips.first(where: { k in (k.locked || c.lane(k.lane).locked) && !safe.contains(k.id) && out.contains { $0.1 > k.start && $0.0 < k.end } }) { throw CommandError("\(shut.label) is locked and lies over pauses that would be cut. Unlock it, or name it in “keep”.") }
            for r in out.reversed() {
                let had = p.comp(c.id).map { Timeline.transitions($0) } ?? []
                Timeline.cutOut(r.0, r.1, keep: keep, whole: whole, comp: c.id, in: &p)
                mend(had, c.id, in: &p)
            }
            let now = p.comp(c.id) ?? c, seen = Edits.pictureEnd(now), end = seen > 0 ? seen : now.clips.filter { !keep.contains($0.id) }.map(\.end).max() ?? 0
            for k in beds where k.start < end && k.end > end + c.frame && k.end <= c.duration + c.frame { Timeline.trim(k.id, atStart: false, to: end, ripple: false, comp: c.id, in: &p) }
            // A picture that lay over little more than a pause would only flash now.
            Timeline.remove(Set(now.clips.filter { k in whole.contains(k.id) && k.lane != 0 && k.duration < min(0.4, (c.clip(k.id)?.duration ?? 0) * 0.4) }.map(\.id)), comp: c.id, in: &p)
            return ((out.count, out.reduce(0) { $0 + $1.1 - $1.0 }, c.duration, c.id, p), "Cut out \(Read.count(out.count, "pause"))")
        }
        let c = new.comp(comp), less = f.comp.clips.filter { k in c?.clip(k.id).map { $0.duration < k.duration - f.comp.frame / 2 } ?? true }.map(\.id)
        let rest = still.filter { !keep.contains($0.id) && !less.contains($0.id) }, over = f.comp.clips.filter { whole.contains($0.id) && less.contains($0.id) }
        let away = f.comp.clips.filter { c?.clip($0.id) == nil && !Timeline.isGap($0) }, mute = away.filter { own.contains($0.id) }
        let shorter = over.filter { c?.clip($0.id) != nil }, lost = away.filter { !own.contains($0.id) }
        // (Music that went on after the last picture ends with it now.)
        let ends = beds.filter { less.contains($0.id) }, long = beds.filter { !less.contains($0.id) }
        if !ends.isEmpty { notes.insert(" \(Finder.some(ends)) \(ends.count == 1 ? "goes on under the cuts and ends" : "go on under the cuts and end") with the picture.", at: 0) }
        if !long.isEmpty { notes.insert(" \(Finder.some(long)) stayed whole.", at: 0) }
        if !rest.isEmpty { notes.append(" \(Finder.some(rest)) stayed whole: nobody talks in \(rest.count == 1 ? "it" : "them").") }
        if !shorter.isEmpty { notes.append(" \(Finder.some(shorter)) \(shorter.count == 1 ? "was" : "were") put over it and got shorter, in one piece.") }
        if !lost.isEmpty { notes.append(" \(Finder.some(lost)) lay over a pause and went with it.") }
        if !mute.isEmpty { notes.append(" \(Finder.some(mute)) \(mute.count == 1 ? "was" : "were") a pause from start to end, so \(mute.count == 1 ? "it is" : "they are") gone.") }
        if cuts == 0, named, !voices.isEmpty, voices.allSatisfy({ k in silent(k) && music.contains { $0.id == k.id } }) {
            return CommandResult("Nothing was cut: nobody talks in \(Finder.some(voices)). To take \(voices.count == 1 ? "it" : "them") out of the video: \(Show.call("delete_clips", ["clip": .string(voices.map(\.id).joined(separator: ", "))])).", data: ["cuts": 0])
        }
        if cuts == 0 { return CommandResult("No pause of \(Show.seconds(minimum)) or more was found in \(Finder.some(voices))\(voices.allSatisfy(silent) ? ": nobody talks in \(voices.count == 1 ? "it" : "them")." : (below.isEmpty ? ". “threshold” -30 finds more, “minimum” 0.3 shorter ones." : "."))\(notes.joined())", data: ["cuts": 0]) }
        if let c { Edits.tellMet(f.comp, c, call) }
        return CommandResult("Cut \(Read.count(cuts, "pause")) out (\(Show.seconds(gone))): \(f.whole("the timeline")) went from \(Show.time(old)) to \(Show.time(c?.duration ?? 0)).\(notes.joined())", data: ["cuts": .num(cuts), "seconds": .number(gone.tidy), "ends": .list(ends.map(\.id)), "duration": .number((c?.duration ?? 0).tidy)])
    }

    // MARK: Other shapes

    /// Whether a clip leaves bars in the frame.
    static func hasBars(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        guard [.video, .image, .comp].contains(k.kind), k.fit == .fit || k.fit == .none else { return false }
        let n = Sizing.natural(k, p, c)
        return n.x < c.size.x * 0.97 || n.y < c.size.y * 0.97
    }

    /// The same, unless a soft copy of it fills them.
    static func showsBars(_ k: Clip, _ p: Project, _ c: Comp) -> Bool { !k.blursBars && hasBars(k, p, c) }

    /// By how much a picture is turned, and how large it has to be to fill the frame like that, in percent. nil when it stands upright, or on its head.
    private static func turn(_ k: Clip, _ p: Project, _ c: Comp) -> (by: Double, scale: Double)? {
        let by = Evaluator(project: p, comp: c).value(k, "rotation", at: k.duration / 2).number, n = Sizing.natural(k, p, c), s = abs(sin(by * .pi / 180)), o = abs(cos(by * .pi / 180))
        guard s > 0.01, n.x * n.y > 0 else { return nil }
        return (by, (max((c.size.x * o + c.size.y * s) / n.x, (c.size.x * s + c.size.y * o) / n.y) * 100 - 0.001).rounded(.up))
    }

    /// Fills the frame by being cropped, and would have bars without that.
    private static func isCropped(_ k: Clip, _ p: Project, _ c: Comp) -> Bool { var x = k; x.fit = .fit; return k.fit == .fill && hasBars(x, p, c) }

    /// Whether a picture fills the frame from its start to its end, turned and large as it is.
    private static func isFull(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        let e = Evaluator(project: p, comp: c)
        return [k.start, k.start + k.duration / 2, k.end - c.frame].allSatisfy { Sizing.fills(k, p, c, at: $0, e) }
    }

    /// Makes a picture just as large as it has to be to fill the frame, turned as it is: what is larger would lose more than it has to.
    private static func crop(_ k: inout Clip, _ p: Project, _ c: Comp) {
        let turn = turn(k, p, c), s = k.prop("scale")
        if turn == nil { k.fit = .fill }
        // (What grows out of nothing is as large as it is afterwards.)
        let sizes: [Vec2] = s.keys.isEmpty ? [s.value.point] : s.keys.map(\.v.point), least = sizes.map { min(abs($0.x), abs($0.y)) }.filter { $0 > 1 }.min() ?? 100, goal = turn?.scale ?? 100
        if abs(least - goal) > 0.01 { k.props["scale"] = s.grown(goal / least) }
        // Off the middle it would leave a side of the frame empty.
        if let q = k.props["position"], !q.isAnimated, !isFull(k, p, c) { k.props["position"] = nil }
    }

    /// Where the eye goes first in some clips, by their media. One that can't be looked at isn't in it.
    static func focus(_ clips: [Clip], _ p: Project, _ tools: Tools) -> [ID: [Double]] {
        let until = Date().addingTimeInterval(10), id = p.id
        let list = clips.compactMap { k in p.item(k.media).map { (k.id, $0, k.sourceIn + k.sourceDuration / 2) } }
        let seen = Tools.parallel(list, width: 3) { k, m, t in Date() < until ? (try? tools.picture(of: m, project: id, at: m.kind == .image ? 0 : t)).map { (k, Analysis.focus($0)) } : nil }
        return Dictionary(seen.compactMap { $0 }) { a, _ in a }
    }

    /// Shifts a picture that is cropped, so that a point of it comes as near to the middle of the frame as its edges allow.
    static func aim(_ k: inout Clip, at focus: [Double], _ p: Project, _ c: Comp) {
        // At its smallest, and never counting on more than its own size: movements need what they have beyond that.
        let scale = k.prop("scale"), least = ([scale.value] + scale.keys.map(\.v)).map(\.point).min { abs($0.x) < abs($1.x) } ?? Vec2(100, 100)
        let n = Sizing.natural(k, p, c), s = Vec2(least.x.clamped(-100, 100), least.y.clamped(-100, 100)) * 0.01, a = k.prop("rotation").value.number * .pi / 180, way = Vec2(cos(a), sin(a))
        // Corners of a picture that lies askew would show.
        guard focus.count == 2, abs(way.x * way.y) < 1e-6 else { return }
        func turned(_ v: Vec2) -> Vec2 { Vec2(v.x * way.x - v.y * way.y, v.x * way.y + v.y * way.x) }
        let at = turned(Vec2((focus[0] - 0.5) * n.x * s.x, (focus[1] - 0.5) * n.y * s.y)), size = turned(Vec2(n.x * s.x, n.y * s.y))
        func by(_ at: Double, _ size: Double, _ frame: Double) -> Double { let room = max(0, (abs(size) - frame) / 2); return (-at).clamped(-room, room).rounded() }
        let shift = Vec2(by(at.x, size.x, c.size.x), by(at.y, size.y, c.size.y))
        if shift != .zero { k.props["position"] = k.prop("position").grown(1, shift) }
    }

    /// What was cropped, and how large it is for that. One that is turned keeps its middle, so there nobody has looked where the eye goes.
    private static func cropped(_ list: [Clip], _ p: Project, _ c: Comp, was: Comp?, _ call: Call) -> String {
        func size(_ k: Clip) -> String? { was?.clip(k.id).flatMap { o in o.prop("scale") == k.prop("scale") ? nil : "\(k.id): its scale is \(Show.prop(k.prop("scale"), ClipProps.scale)) now (it was \(Show.prop(o.prop("scale"), ClipProps.scale)))" } }
        let moved = list.filter { k in was?.clip(k.id)?.props["position"].map { !$0.isAnimated && $0 != k.prop("position") } ?? false }, open = list.filter { !isFull($0, p, c) }
        if !moved.isEmpty { call.warn("\(Finder.some(moved)) \(moved.count == 1 ? "was" : "were") moved for that: where \(moved.count == 1 ? "it was, it" : "they were, they") left a side of the frame empty.") }
        if !open.isEmpty { call.warn("\(Finder.some(open)) \(open.count == 1 ? "moves" : "move"), so at times a part of the frame is still empty.") }
        let turned = list.filter { turn($0, p, c) != nil }, plain = list.filter { turn($0, p, c) == nil }, sizes = plain.compactMap(size)
        var out = plain.isEmpty ? [] : ["\(Finder.some(plain)) fill\(plain.count == 1 ? "s" : "") the frame now; what sticks out is cut off, far from what the eye goes to. Shift the picture with “position” if something important is missing.\(sizes.isEmpty ? "" : " \(sizes.joined(separator: "; ")).")"]
        for k in turned {
            let whole = Sizing.box(k, p, c, at: k.start + k.duration / 2).map { $0.max.x - $0.min.x < c.size.x * 1.01 && $0.max.y - $0.min.y < c.size.y * 1.01 } ?? false
            out.append("\(k.label) fills the frame now, turned by \((turn(k, p, c)?.by ?? 0).tidy.short)° as it is, and \(whole ? "nothing of it is cut off" : "what sticks out is cut off").\(size(k).map { " \($0)." } ?? "")")
        }
        return out.joined(separator: " ")
    }

    static func fit(_ call: Call) throws -> CommandResult {
        let style = try call.choice("style", ["blur", "crop"], also: ["fill": "crop", "cover": "crop", "blurred": "blur", "background": "blur", "zoom": "crop"]) ?? "blur", blur = try call.number("blur")
        func wanted(_ f: Finder) throws -> (all: [Clip], list: [Clip]) {
            // (The clips first: those inside a group are found there.)
            let named = try call.has("clip") ? f.editable() : nil, c = f.comp, all = named ?? c.clips.filter { $0.lane == 0 && !$0.locked && !c.lane(0).locked }
            if let named, !named.isEmpty, named.allSatisfy({ $0.kind == .audio }) { throw CommandError("\(Finder.some(named)) \(named.count == 1 ? "is" : "are") only heard, so there is no picture to fit.") }
            if let named, !named.isEmpty, named.allSatisfy({ [.audio, .text, .shape, .null].contains($0.kind) }), case let seen = named.filter({ $0.kind != .audio }) {
                throw CommandError("fit_media is for pictures that leave a part of the frame black, and \(Finder.some(seen)) \(seen.count == 1 ? "is" : "are") none. To make \(seen.count == 1 ? "it" : "them") bigger or smaller: \(Show.call("set", ["clip": .string(seen.map(\.id).joined(separator: ", ")), "set": ["scale": "<percent>"]])).")
            }
            return (all, all.filter { style == "crop" ? hasBars($0, f.project, c) && !isFull($0, f.project, c) || isCropped($0, f.project, c) && $0.props["position"] == nil : hasBars($0, f.project, c) })
        }
        // What is cropped is looked at first: changes may run on the main thread, which has no time for that.
        let before = try call.project(), focus = style == "crop" ? try self.focus(wanted(call.finder(before)).list, before, call.engine.tools) : [:]
        var idle = ""
        let (done, comp, new): ([ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), asked = call.has("clip"), w = try wanted(f), all = w.all, c = f.comp
            var list = w.list
            // Who wants a blurred copy behind clips that were cropped before wants to see all of them again.
            if call.has("style"), style == "blur", list.isEmpty {
                list = all.filter { isCropped($0, p, c) }
                for i in list.indices { list[i].fit = .fit; Edits.change(list[i].id, c.id, in: &p) { $0.fit = .fit } }
            }
            // (Who says “all” doesn't mean the words.)
            let names = asked ? (try? call.names("clip")) ?? [] : [], given = names.compactMap { try? f.clips(.string($0)) }.filter { l in !l.contains { [.video, .image, .comp].contains($0.kind) } }.joined().map(\.id)
            let other = all.filter { [.audio, .text, .shape].contains($0.kind) && given.contains($0.id) }
            if !other.isEmpty { call.warn("\(Finder.some(other)) \(other.count == 1 ? "is no picture, so it" : "are no pictures, so they") stayed as \(other.count == 1 ? "it was" : "they were").") }
            // (A picture that was made smaller has the shape of the frame, and doesn't fill it all the same.)
            let pics = all.filter { [.video, .image, .comp].contains($0.kind) && !Timeline.isGap($0) }, one = pics.count == 1, small = pics.filter { k in
                let t = k.start + k.duration / 2
                return Sizing.box(k, p, c, at: t).map { b in max(b.min.x, -b.max.x) > c.size.x * -0.48 || max(b.min.y, -b.max.y) > c.size.y * -0.48 || turn(k, p, c) != nil && !Sizing.fills(k, p, c, at: t) } ?? false
            }
            let less = small.filter { turn($0, p, c) == nil }, turned = small.compactMap { k in turn(k, p, c).map { "\(k.label) is turned by \($0.by.tidy.short)°, and so it doesn't fill the frame. To let it fill it: \(Show.call("set", ["clip": .string(k.id), "set": ["scale": .number($0.scale), "position": "center"]]))." } }
            let blurs = style == "blur" ? " To blur the picture itself use add_effect: “backgroundBlur” is for what is behind a person, “gaussianBlur” for all of it." : ""
            idle = all.isEmpty ? "Nothing to do: \(c.clips.contains { $0.lane == 0 } ? "what lies on the main lane is locked" : "there is no clip on the main lane")."
                : !list.isEmpty ? "Nothing to do: all of these clips have a background already.\(blurs)"
                : small.isEmpty ? "Nothing to do: \(asked && !pics.isEmpty ? "\(Finder.some(pics)) \(one ? "fills" : "fill")" : "all clips on the main lane fill") the frame already.\(blurs)"
                : "Nothing was changed: " + (turned + (less.isEmpty ? [] : ["\(Finder.some(less)) \(less.count == 1 ? "was" : "were") made smaller or moved, and so \(less.count == 1 ? "it doesn't" : "they don't") fill the frame. To let \(less.count == 1 ? "it" : "them") fill it: \(Show.call("set", ["clip": .string(less.map(\.id).joined(separator: ", ")), "set": ["scale": 100, "position": "center"]]))."])).joined(separator: " ")
            var done: [ID] = []
            for k in list {
                if style == "crop" {
                    let q = p
                    done.append(k.id)
                    Edits.change(k.id, c.id, in: &p) { x in
                        if !isFull(k, q, c) { crop(&x, q, c) }
                        x.blurBars(false)
                        if let at = focus[k.id], x.props["position"] == nil { aim(&x, at: at, q, c) }
                    }
                    continue
                }
                // Once is enough.
                if k.blursBars, blur == nil { call.warn("\(k.label) has a background already."); continue }
                let new = p.newID("e")
                done.append(k.id)
                Edits.change(k.id, c.id, in: &p) { $0.blurBars(true, new, blur: blur) }
            }
            return ((done, c.id, p), style == "crop" ? "Fill the frame" : "Blurred background")
        }
        let c = new.comp(comp), k = done.compactMap { c?.clip($0) }
        if k.isEmpty { return CommandResult(idle) }
        if style == "crop", let c { return CommandResult(cropped(k, new, c, was: before.comp(comp), call), data: ["clip": .str(done.first), "clips": .list(done)]) }
        return CommandResult("\(Finder.some(k)) \(k.count == 1 ? "has" : "have") a blurred copy behind \(k.count == 1 ? "it" : "them") now: the effect “fillBars” (\(Show.made(k.map { x in (x.id, x.effects.filter { $0.type == "fillBars" }.map(\.id)) }))), with the settings blur, light, color and zoom.", data: ["clip": .str(done.first), "clips": .list(done)])
    }
}
