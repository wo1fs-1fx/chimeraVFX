import EditCore
import EditRender
import Foundation

extension Arg {
    static let at = Arg("at", .time, "Second of the video at which it starts", aliases: ["start", "start_time", "time", "begin", "timeline_start"])
    static let end = Arg("end", .time, "End on the timeline, instead of a duration", aliases: ["end_time", "until", "to"])
    static let duration = Arg("duration", .time, "Length in seconds", aliases: ["length", "dur", "seconds"])
    static let after = Arg("after", .clip, "Right after this clip", aliases: ["behind"])
    static let before = Arg("before", .clip, "Right before this clip")
    static let lane = Arg("lane", .integer, "0 is the main lane; 1, 2… over it, -1, -2… below", aliases: ["track", "layer"])
    static let how = Arg("how", .choice(["append", "insert", "overwrite", "connect"]), "append: at the end; insert: push later clips on; overwrite: replace what is there; connect: on a free lane, nothing else moves", aliases: ["placement", "mode", "insert_mode", "place"])
    static let comp = Arg("comp", .text, "Composition, when it isn't the main one", aliases: ["composition"])
    static let motion = Arg("motion", .text, "Ready-made movement, or several (list_effects: motions)", aliases: ["animation", "enter", "motions", "anim"])
    static let effect = Arg("effect", .text, "Effect to put on it (list_effects), or several with commas", aliases: ["effects", "filter", "fx"])
}

extension Op {
    static let clipOps: [Op] = [
        Op("add_clip", .clips, .changes, "Puts media on the timeline: at the end of the main lane, or where you say. Several files follow each other. Sound goes below, from the start. Properties like scale can be given too", [
            .need("media", .media, "Media id, name or full path of a file; several with commas", aliases: ["file", "path", "source", "src", "item", "media_id", "files", "clip", "filename", "id", "url", "video", "image", "photo", "audio", "music", "sound", "clips", "videos", "images", "photos", "paths", "inputs"]),
            .at, .after, .before, .lane, .how,
            Arg("in", .time, "First second of the file that is used", aliases: ["source_in", "from", "source_start", "in_point", "trim_start", "clip_start", "start_from", "media_start", "file_start", "start_offset", "trim_in"]),
            Arg("out", .time, "Last second of the file that is used", aliases: ["source_out", "source_end", "out_point", "trim_end", "clip_end", "media_end", "file_end", "trim_out"]),
            Arg("duration", .time, "How many seconds of it play, of each if there are several; all of it without it", aliases: Arg.duration.aliases + ["durations", "lengths"]), .end,
            Arg("speed", .number, "2 is twice as fast, 0.5 half speed; with \"slowMotion\": \"opticalFlow\" slow videos move smoothly"),
            Arg("volume", .number, "Sound in percent: 100 as recorded, 0 silent"),
            Arg("fit", .choice(["fit", "fill", "blur", "stretch", "none"]), "fit: all of it shows, maybe with bars; fill: covers the frame, cut off; blur: all of it, over a soft copy of itself"),
            .motion, .effect, .comp,
        ], aliases: ["add_video", "add_image", "add_audio", "add_music", "add_photo", "insert_clip", "place_clip", "append_clip", "add_media_to_timeline", "add_to_timeline", "add_sound"], order: ["media", "at"], example: ["media": "beach.mov", "in": 2, "duration": 4], reading: { given, rest in
            Adding.placed(&given, &rest)
            // "trim_to_video": true: music that stops with the picture.
            let whole: Set<String> = ["trimtovideo", "fittovideo", "matchvideo", "matchvideolength", "matchvideoduration", "trimtotimeline", "fittotimeline", "fitduration", "matchduration", "endwithvideo", "endwithpicture", "untilend", "fulllength"]
            if given["end"] == nil, given["duration"] == nil, let k = rest.keys.first(where: { whole.contains(Easing.key($0)) }), rest[k]?.bool == true { (given["end"], rest[k]) = ("end", nil) }
            if let d = Adding.several(given, rest) { throw d }
            // "solid black" is no file.
            if let w = given["media"]?.text.map(Op.words), w.contains("solid"), let op = Op.find("add_solid"), case let color = w.filter({ !["solid", "color", "background", "clip"].contains($0) }).joined(separator: " "), Read.color(.string(color)) != nil {
                var args = given.merging(rest) { a, _ in a }
                (args["media"], args["fit"], args["color"]) = (nil, nil, .string(color))
                throw Detour(op: op, args: args, note: "A plain color is add_solid.")
            }
        }, run: Adding.media),
        Op("add_text", .clips, .changes, "Puts a new text over the video (set changes one that is there). Any text property can be given: weight, strokeWidth, boxColor…", [
            .need("text", .text, "The words themselves, as plain text, not as a list; \\n starts a new line", aliases: ["content", "caption", "title", "string", "message", "texts", "lines", "words"]),
            .at, .duration, .end,
            Arg("position", .value, "Where: \"center\", \"top\", \"bottom left\"… or \"x, y\" in pixels from the middle. Without it the middle, or beside other text", aliases: ["pos", "location", "place", "xy"]),
            Arg("size", .number, "Letter size in pixels; 96 is a title, 48 a subtitle", aliases: ["font_size", "text_size"]),
            Arg("color", .value, "Letter color, like white or #FFCC00", aliases: ["text_color", "font_color"]),
            Arg("font", .text, "Font family; Archivo without it", aliases: ["font_family"]),
            .motion, .lane, .effect, .comp,
        ], aliases: ["text", "add_label"], order: ["text", "at"], example: ["text": "Rome, 1962", "at": 1, "duration": 3, "position": "bottom left", "size": 72], reading: { given, rest in
            Adding.placed(&given, &rest)
            // "anchor": "bottom": a place
            if given["position"] == nil, let k = rest.keys.first(where: { ["anchor", "placement", "gravity", "verticalalign", "valign", "verticalposition", "screenposition"].contains(Easing.key($0)) && rest[$0]?.text.flatMap(ParamSpec.namedSpot) != nil }) { given["position"] = rest.removeValue(forKey: k) }
            // {"set": {"text": "Hello", "size": 40}}, as set takes it
            if given["text"] == nil, let k = rest.keys.sorted().first(where: { rest[$0].map(Call.unpacked)?.object?.keys.contains("text") ?? false }), let o = rest.removeValue(forKey: k).map(Call.unpacked)?.object {
                for (n, v) in o { if let a = Op.find("add_text")?.arg(n) { given[a.name] = given[a.name] ?? v } else { rest[n] = rest[n] ?? v } }
            }
            guard let j = given["text"], case let u = Call.unpacked(j) else { return }
            if let d = Adding.several("add_text", u, given, rest) { throw d }
            // ["Milk", "Eggs"], or a list that was written into the text: its parts are lines.
            if let l = Read.lines(j) { given["text"] = .string(l.joined(separator: "\n")); return }
            // {"text": {"content": "Hello", "color": "gold"}}, also as the only one in a list
            guard let o = u.object ?? (u.array?.count == 1 ? u.array?[0].object : nil), let k = o.keys.first(where: { ["content", "text", "value", "string"].contains(Easing.key($0)) }) else { return }
            given["text"] = o[k]
            for (n, v) in o where n != k { if let a = Op.find("add_text")?.arg(n) { given[a.name] = given[a.name] ?? v } else { rest[n] = rest[n] ?? v } }
        }, run: Adding.text),
        Op("add_title", .clips, .changes, "Puts a designed, animated title on the video: lower thirds, openers, captions, credits", [
            Arg("title", .text, "The design, like \"Neon Sign\" (list_effects: titles), or its kind, like \"lower third\"; Clean Title without it"),
            Arg("texts", .lines, "What it says: the title first, then the smaller text under it. (Lines of one size: one add_text)", aliases: ["text", "fields", "lines", "content"]),
            .at, .duration, .end, Arg("position", .value, "Where, like \"top\" or \"0, -600\" (from the middle); where the design has it without it", aliases: ["pos", "xy"]),
            Arg("scale", .number, "How large, in percent of the design", aliases: ["zoom"]), Arg("color", .value, "Main color, instead of the design's own, or that of the words"),
            Arg("motion", .text, "How it arrives, like \"bounce\"; the design's own way without it", aliases: Arg.motion.aliases), .lane, .comp,
        ], aliases: ["apply_title", "title"], order: ["title", "texts", "at"], example: ["title": "lower third", "texts": ["Ada Lovelace", "Mathematician"], "at": 2], reading: { given, rest in
            Adding.timed(&given, &rest)
            Adding.design(&given, &rest)
            if let d = given["texts"].map(Call.unpacked).flatMap({ Adding.several("add_title", $0, given, rest) }) { throw d }
        }, run: Adding.title),
        Op("list_titles", .clips, .none, "The title designs with their fields", [Arg("query", .text, "Words to look for, or a group: titles, lower thirds, captions, kinetic, credits, social", aliases: ["search", "group", "category", "filter"])],
           aliases: ["titles", "title_presets"], order: ["query"]) { try Library.titles($0) },
        Op("add_shape", .clips, .changes, "Puts a shape over the video: rectangle, ellipse, line, arrow, star, heart, bubble… Any shape property can be given", [
            Arg("shape", .choice(ClipProps.shapes.map(\.id)), "", aliases: ["type", "kind", "form"]),
            .at, .duration, Arg("end", .time, Arg.end.help, aliases: ["end_time", "until"]),
            Arg("position", .value, "Where: \"center\", \"top right\"… or \"x, y\" in pixels from the middle; the middle without it", aliases: ["pos", "location", "xy"]),
            Arg("size", .value, "Width and height in pixels, like \"400, 200\"", aliases: ["shape_size", "dimensions"]),
            Arg("from", .value, "Lines and arrows: where they start, like \"20%, 80%\" or \"bottom left\"", aliases: ["start_point", "from_point", "p1"]),
            Arg("to", .value, "And where they end; an arrow points there", aliases: ["end_point", "to_point", "p2", "point_at", "points_to"]),
            Arg("fill", .value, "Color inside; \"clear\" for none", aliases: ["color", "fill_color"]),
            Arg("stroke", .value, "Outline color", aliases: ["stroke_color", "outline_color", "border_color"]), Arg("strokeWidth", .number, "Outline thickness in pixels", aliases: ["outline", "border", "line_width", "thickness"]),
            .motion, .lane, .comp,
        ], aliases: ["shape", "add_rectangle", "add_circle", "draw_shape", "add_line", "add_box"], order: ["shape", "at"], example: ["shape": "ellipse", "size": "300, 300", "fill": "gold", "position": "top right"], reading: Adding.ends, run: Adding.shape),
        Op("add_solid", .clips, .changes, "Puts a full frame of one color on the timeline, for backgrounds and pauses", [
            Arg("color", .value, "Like navy or #101820", aliases: ["fill", "background"]), .duration, .at, .after, .before, .lane, .how, .end, .comp,
        ], aliases: ["add_color", "add_background", "solid", "add_black"], order: ["color"], example: ["color": "#101820", "duration": 3], reading: { given, rest in
            // "type": "gradient", "colors": ["pink", "navy"]: a background that is more than one color.
            let kind = rest.keys.first { ["type", "kind", "style", "generator", "background"].contains(Easing.key($0)) }, colors = rest.first { Easing.key($0.key) == "colors" }.map { Call.unpacked($0.value).array?.count ?? 0 } ?? 0
            let name = kind.flatMap { rest[$0]?.text }.flatMap { Words.known($0, [.generator])?.id } ?? given["color"]?.text.flatMap { Read.color(.string($0)) == nil ? Words.known($0, [.generator])?.id : nil }
            if let g = name ?? (colors > 1 ? "gradient" : nil), let op = Op.find("add_generator") {
                var args = given.merging(rest) { a, _ in a }
                if let kind { args[kind] = nil }
                if given["color"]?.text.map({ Read.color(.string($0)) == nil }) ?? false { args["color"] = nil }
                args["generator"] = .string(g)
                throw Detour(op: op, args: args, note: "A solid has one color, so add_generator was used.")
            }
            Adding.timed(&given, &rest)
        }, run: Adding.solid),
        Op("add_adjustment", .clips, .changes, "Puts an adjustment clip on top: its effects change everything below it", [
            .effect, Arg("look", .value, "One grade over everything: a look, as in apply_look", aliases: ["grade", "lut"]), .at, .duration, .end, .lane, .comp,
        ], aliases: ["add_adjustment_layer", "adjustment_layer", "adjustment"], order: ["effect"], example: ["effect": "filmGrain"], reading: Adding.timed, run: Adding.adjustment),
        Op("add_generator", .clips, .changes, "Puts a moving picture on the timeline that needs no file: gradient, clouds, aurora, starfield, synthHorizon, neonTunnel, confetti, audioBars, countdown… (list_effects, kind generator)", [
            .need("generator", .text, "Which one, like \"aurora\"", aliases: ["type", "effect", "name", "kind"]),
            Arg("settings", .object, "Its settings, like {\"speed\": 1}", aliases: ["params", "values", "options"]), Arg("preset", .text, "One of its presets"),
            .at, .duration, .end, .after, .before, .lane, .how, .comp,
        ], aliases: ["generator", "add_generated"], order: ["generator"], example: ["generator": "gradient", "duration": 5], reading: Adding.drawn, run: Adding.generator),
    ]
}

/// Where new clips go.
struct Spot {
    enum Usual { /// After the last clip of the main lane.
        case main
        /// On a free lane above, from the start.
        case above
        /// On a free lane below, from the start.
        case sound }

    /// Puts a clip where the arguments say, or where its kind usually goes. Explains what turned out differently from what was asked.
    /// - Parameter hides: It fills the frame, so words that are there have to stay in front of it.
    /// - Parameter long: How long it is with those that follow it: before another clip they end together.
    static func place(_ clip: Clip, _ usual: Usual, hides: Bool = false, long: Double? = nil, _ call: Call, _ f: Finder, in p: inout Project) throws -> Clip {
        guard let c = p.comp(home(call, f).id) else { return clip }
        let given = try way(call), row = Edits.pictureEnd(c)
        var k = clip
        var how = given
        var lane = try call.lane(c)
        let t = try f.moment("at")
        var next: Clip?
        if let j = call["after"] ?? call["before"] {
            // The first clip has nothing beside it, whatever was expected there. (A clip by its number was somewhere, so that is told.)
            if c.clips.isEmpty, j.text?.range(of: #"^\s*c\d+\s*$"#, options: .regularExpression) == nil { call.warn("The timeline was empty, so there was no \(Read.quoted(j)) to go \(call.has("after") ? "after" : "before").") } else { next = try f.clip(j) }
        }
        let isBelow = Self.isBelow(usual, lane, next), wasMain = lane == 0
        if isBelow { (lane, how) = (nil, how == "append" && t == nil && next == nil ? "append" : "connect") }
        // “connect” moves nothing, and in the row of the main lane all that comes after it would have to make room.
        let beside = next.map { Titles.asOne($0, c) }, start = beside.map { call.has("after") ? $0.end : $0.start } ?? t ?? 0
        let isOver = !isBelow && how == "connect" && c.magnetic && (lane ?? beside?.lane) == 0 && (start < row - c.frame || c.lane(0).locked)
        if isOver { lane = nil }
        if let lane { try Finder.open(lane, c, p, else: lane == 0 ? "" : " Without “lane” a free one is taken.") }
        if let a = beside {
            k.lane = lane ?? (isBelow ? -1 : isOver ? 1 : a.lane)
            how = how ?? (k.lane == a.lane ? "insert" : "connect")
            // (Only what goes in between the two moves that clip on. All else ends where it begins.)
            k.start = call.has("after") ? a.end : how == "append" || how == "insert" && k.lane == a.lane ? a.start : a.start - (long ?? k.duration)
            if k.start < -1e-6 { call.warn("Nothing can start before 0, so it starts at 0."); k.start = 0 }
        } else if let t {
            k.start = t
            switch usual {
            case .main:
                let isLast = t >= row - c.frame
                // (Where the main lane has gaps it starts at that time. The “end” is that of the pictures.)
                if lane == nil, how == nil { how = isLast && (c.magnetic || Easing.key(call["at"]?.text ?? "").hasPrefix("end")) ? "append" : "connect"; k.lane = isLast ? 0 : 1; if isLast { k.start = max(t, row) } } else { k.lane = lane ?? (how == "connect" ? 1 : 0); how = how ?? "connect" }
            case .above: k.lane = lane ?? 1; how = how ?? "connect"
            case .sound: k.lane = lane ?? -1; how = how ?? "connect"
            }
        } else {
            switch usual {
            case .main: k.lane = lane ?? (how == "connect" ? 1 : 0); how = how ?? "append"; if how == "connect" { k.start = 0 }
            case .above: k.lane = lane ?? 1; how = how ?? (lane == 0 ? "append" : "connect"); k.start = 0
            case .sound: k.lane = lane ?? -1; how = how ?? "connect"; k.start = 0
            }
        }
        // (Above and below it a free lane is taken.)
        if k.lane == 0 { try Finder.open(0, c, p, else: " To lay it over the pictures instead add \"how\": \"connect\".") }
        // (None that is hidden or muted: there it would be gone. Beside a clip it stays with that one.)
        if lane == nil, k.lane != 0, k.lane != beside?.lane { while !Timeline.isOpen(k.lane, in: c) { k.lane += k.lane < 0 ? -1 : 1 } }
        // It is put there to be seen: where no lane was named it goes in front of what fills the frame at that time.
        if lane == nil, k.lane > 0, try [nil, "connect"].contains(way(call)), case let front = Edits.front(k.start, k.start + k.duration, p, c), front > k.lane + (how == "insert" ? 1 : 0) { (k.lane, how) = (front, "connect") }
        let want = k
        var placed: Clip
        if how == "overwrite" { placed = try overwrite(k, call, f, in: &p) } else {
            let way = Timeline.Placement(rawValue: ["append": "append", "insert": "insert"][how ?? ""] ?? "free") ?? .free
            placed = p.edit(c.id) { Timeline.place(k, way, in: &$0) } ?? k
        }
        if isBelow, wasMain || given != nil && given != "connect" { call.warn("Sound goes below the pictures, so it is on \(Show.lane(placed.lane)). On the main lane the picture would be black while it plays.") }
        if isOver, wasMain { call.warn("Lane 0 is taken there, so it went to lane \(placed.lane).") }
        if t != nil || next != nil, abs(placed.start - c.snapToFrame(want.start)) > c.frame * 0.6 {
            if given == "append", placed.lane != 0 || !c.magnetic || want.start < placed.start {
                let side = call.has("after") ? "after" : "before", time = Show.time(want.start)
                let there: (name: String, args: [String: JSON]) = next.map { ("right \(side) \($0.id)", [side: .string($0.id)]) } ?? (placed.lane == 0 ? "over the others at \(time)" : "at \(time)", ["to": .number(want.start.tidy), "lane": placed.lane == 0 ? 1 : .null])
                call.warn("“append” puts it at the end, so it starts at \(Show.time(placed.start)). To have it \(there.name): \(Show.call("move", .object(there.args.merging(["clip": .string(placed.id)]) { $1 }))).")
            } else if c.clips.contains(where: { $0.lane == placed.lane && $0.start < want.start - 1e-6 && $0.end > want.start + 1e-6 }) {
                call.warn("\(Show.time(want.start)) is inside another clip, so it went in at the nearest cut, \(Show.time(placed.start)). Use split first to cut there, or \(call.op.arg("how") == nil ? "leave out “lane”" : "how=connect") to lay it on top.")
            } else if placed.lane == 0, c.magnetic { call.warn("The main lane has no gaps, so it starts right after the clip before it, at \(Show.time(placed.start)), not at \(Show.time(want.start)).") }
        }
        if hides { slideUnder([placed.id], from: lane ?? 1, lane == nil ? .front : .on, call, c.id, in: &p); placed = p.comp(c.id)?.clip(placed.id) ?? placed }
        if let lane, placed.lane != lane, call["lane"].map({ Read.number($0) != nil }) ?? false { call.warn("Lane \(lane) is taken there, so it went to lane \(placed.lane).") }
        // (As the lanes are now: a clip that goes under words can get a lane of its own.)
        if let s = unseen(placed, p.comp(c.id) ?? c, p) { call.warn(s) }
        return placed
    }

    /// Sound that was to go to the main lane, or beside a picture, goes below: there would be no picture for as long as it plays.
    static func isBelow(_ usual: Usual, _ lane: Int?, _ next: Clip?) -> Bool { usual == .sound && (lane == 0 || lane == nil && next.map { $0.lane >= 0 } ?? false) }

    /// Puts a clip over what its lane shows there. What is locked can't give way.
    static func overwrite(_ k: Clip, _ call: Call, _ f: Finder, in p: inout Project) throws -> Clip {
        guard let c = p.comp(f.comp.id), case let e = c.frame / 2, case let from = c.magnetic && k.lane == 0 ? Timeline.joining(k.start, in: c) : k.start else { return k }
        let shut = c.clips.filter { $0.lane == k.lane && c.isLocked($0) && $0.start < from + k.duration - e && $0.end > from + e }
        if !shut.isEmpty { do { _ = try f.unlocked(shut) } catch { throw CommandError("\(error) To \(k.kind == .audio ? "hear both" : "lay it over the pictures instead") use \"how\": \"connect\".") } }
        let placed = Edits.overwrite(k, c.id, in: &p)
        Edits.tellReplaced(c, p.comp(c.id), by: [placed], call)
        return placed
    }

    /// Why nobody sees or hears what is put on a lane that was named, or beside a clip that is there.
    static func unseen(_ k: Clip, _ c: Comp, _ p: Project) -> String? {
        let lane = c.lane(k.lane), isSound = k.kind == .audio
        guard isSound ? lane.muted : lane.hidden else { return nil }
        let show: [String: JSON] = ["lane": .num(k.lane), isSound ? "muted" : "hidden": false, "comp": c.id == p.main ? .null : .string(c.id)]
        return "\(Show.big(Show.lane(k.lane))) is \(isSound ? "muted, so nobody hears" : "hidden, so nobody sees") it. To \(isSound ? "hear" : "show") it: \(Show.call("set_lane", .object(show)))."
    }

    /// The same for those that came to such a lane from another one, or are new there.
    static func tellUnseen(_ ids: [ID], since old: Comp?, _ call: Call, _ comp: ID, in p: Project) {
        guard let c = p.comp(comp) else { return }
        for k in ids.compactMap(c.clip) where old?.clip(k.id)?.lane != k.lane { unseen(k, c, p).map(call.warn) }
    }

    /// "at": 0 on the main lane: the clips that were there go on after the new ones, and take along what lies over them.
    static func room(for count: Int = 1, since c: Comp, _ call: Call, in p: Project) {
        guard let now = p.comp(c.id) else { return }
        guard call["at"] != nil, call["how"] == nil else { return Edits.tellMoved(c, now, call) }
        let later = c.clips.filter { k in now.clip(k.id).map { $0.start > k.start + c.frame * 0.6 } ?? false }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        guard let k = later.first, let new = now.clip(k.id) else { return }
        call.warn("\(Finder.some(later, 4)) \(later.count == 1 ? "begins" : "begin") \((new.start - k.start).short) s later now, to make room for \(count == 1 ? "it" : "them").")
    }

    /// The composition it goes to. A clip that is named, or a moment of one, can be in a group, and a finder is there once it has looked for it: so that
    /// comes before anything is read or put in place.
    static func home(_ call: Call, _ f: Finder) -> Comp {
        let told = call.warnings, given = call.asked
        if let j = given["after"] ?? given["before"] { _ = try? f.clip(j) }
        for n in ["at", "end"] { if let j = given[n] { _ = try? f.time(j, n) } }
        call.hush(to: told)
        return f.comp
    }

    /// Where that will be, for those who count the time until an “end”. What nothing is said about goes behind the others in its lane.
    static func begin(_ usual: Usual, _ call: Call, _ f: Finder) throws -> Double {
        if let t = try f.moment("at") { return t }
        if let j = call["after"] ?? call["before"], let a = (try? f.clip(j)).map({ Titles.asOne($0, f.comp) }) { return call.has("after") ? a.end : a.start }
        let lane = try call.lane(f.comp), row = usual == .main || usual == .above && lane == 0
        return try row && way(call) != "connect" ? Timeline.lane(lane ?? 0, of: f.comp).last?.end ?? 0 : 0
    }

    static func way(_ call: Call) throws -> String? {
        try call.choice("how", ["append", "insert", "overwrite", "connect"], also: ["end": "append", "push": "insert", "replace": "overwrite", "overlay": "connect", "free": "connect", "above": "connect", "ripple": "insert"])
    }

    /// After a clip got another time or length, for which its lane may have no room: a picture goes under the words there, like one that is put there.
    /// Where it went all the same is told. `k` is how it was, `lane` the one that was asked for.
    static func settle(_ k: Clip, on lane: Int? = nil, way: Edits.Way = .on, _ call: Call, _ comp: ID, in p: inout Project) {
        guard case let from = lane ?? k.lane, let c = p.comp(comp), let n = c.clip(k.id), n.lane != from else { return }
        if from >= 0, n.lane > from, covers(n, p, c) { slideUnder([k.id], from: max(1, from), way, call, comp, in: &p) }
        if lane == nil, let now = p.comp(comp)?.clip(k.id)?.lane, now != from { call.warn("Another clip is in the way on \(Show.lane(from)), so \(k.id) went to \(Show.lane(now)).") }
    }

    /// The same for several that keep their arrangement, each `up` lanes above where it was. (The clips of a title stay together, so they are left out.)
    static func settle(_ clips: [Clip], up: Int, way: Edits.Way = .on, _ call: Call, _ comp: ID, in p: inout Project) {
        for (lane, was) in Dictionary(grouping: clips.filter { $0.lane + up >= 0 }, by: { $0.lane + up }).sorted(by: { $0.key < $1.key }) {
            guard let c = p.comp(comp), case let e = c.frame / 2, case let row = was.compactMap({ c.clip($0.id) }).filter({ Titles.parts($0.id, c).isEmpty }) else { return }
            var high = row.filter { $0.lane > lane && covers($0, p, c) }
            while !high.isEmpty {
                // (Copies can play at the same time, so each of those needs a lane.)
                let next = high.reduce(into: [Clip]()) { all, k in if all.allSatisfy({ $0.end < k.start + e || $0.start > k.end - e }) { all.append(k) } }
                high.removeAll { k in next.contains { $0.id == k.id } }
                slideUnder(next.map(\.id), from: max(1, lane), way, isOne: clips.count == 1, call, comp, in: &p)
                // (Those that had room there stay beside them.)
                p.edit(comp) { c in
                    for k in row where k.lane == lane { if let i = c.index(k.id), c.clips[i].lane > lane, Timeline.isFree(lane, k.start, k.end, in: c, except: [k.id]) { c.clips[i].lane = lane } }
                }
            }
        }
    }

    /// The lane for adjustment clips that were to go to that one. In the main lane, or where no picture is below them, they would change nothing.
    static func layer(_ lane: Int?, _ clips: [Clip], _ c: Comp, _ call: Call) -> Int? {
        guard let lane, lane <= 0, !clips.isEmpty, clips.allSatisfy({ $0.kind == .adjustment && $0.lane != lane }) else { return lane }
        if lane < 0, c.clips.contains(where: { $0.lane < lane && $0.kind.isVisual && ![.adjustment, .null].contains($0.kind) }) { return lane }
        call.warn("An adjustment clip changes what is below it, so it goes above the main lane.\(lane == 0 ? " On the main lane the picture would be black while it lasts." : "")")
        return 1
    }

    /// It hides words that are below it, or changes them.
    private static func covers(_ k: Clip, _ p: Project, _ c: Comp) -> Bool { k.kind == .adjustment || Check.hides(k, at: k.start + k.duration / 2, p, c) }

    /// `isOne`: only one clip was named, so “it” says which.
    static func slideUnder(_ ids: [ID], from lane: Int, _ way: Edits.Way, isOne: Bool = true, _ call: Call, _ comp: ID, in p: inout Project) {
        let front = Edits.slideUnder(ids, from: lane, way, comp, in: &p)
        guard !front.isEmpty, let c = p.comp(comp), case let who = Titles.some(front, c, 4), case let text = "\(Show.big(who.text)) \(who.count == 1 ? "stays" : "stay") in front of " else { return }
        if !call.warnings.contains(where: { $0.hasPrefix(text) }) { call.warn(text + (ids.count > 1 ? "them." : isOne ? "it." : "\(ids[0]).")) }
    }
}

/// Commands that make clips.
public enum Adding {
    /// "position": 5 or "end" can only be a time: places have two numbers. "from": 1, "to": 3 is a start and an end. And "clip": "c2" is what it
    /// lies over: from the start of that clip, for as long as it lasts.
    @Sendable static func timed(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        // ("motion": "none" is sent with everything by some, also where nothing has a motion.)
        for (k, v) in rest where isMotion(k) && v.text.map(MotionWords.isNone) ?? false { rest[k] = nil }
        // "after": "end" is the end of the timeline, "after": "end of c2" is after c2.
        for (n, sides) in [("after", ["end", "finish"]), ("before", ["start", "beginning", "begin"])] {
            let own = rest.keys.first { Easing.key($0) == n }
            guard let s = (given[n] ?? own.flatMap { rest[$0] })?.text?.trimmingCharacters(in: .whitespaces) else { continue }
            // "after": "0:03.00" is no clip but the time it starts at.
            if s.range(of: #"^\d+(:\d+)+(\.\d+)?$"#, options: .regularExpression) != nil {
                given[n] = nil
                if let own { rest[own] = nil }
                if given["at"] == nil { given["at"] = .string(s) }
                continue
            }
            let whole = "(video|timeline|project|sequence|composition|comp|main lane|everything|all|all clips)", side = "(" + sides.joined(separator: "|") + ")"
            func fits(_ p: String) -> Range<String.Index>? { s.range(of: "^" + p, options: [.regularExpression, .caseInsensitive]) }
            var at: String?, name = s
            if fits("(the )?\(side)( of (the )?\(whole))?$") != nil || fits("(the )?\(whole)$") != nil { at = sides[0] } else if let r = fits("(the )?\(side) of (the )?") { name = String(s[r.upperBound...]) }
            // What lies over the others isn't put between them: it begins where that clip ends.
            if at == nil, given[n] == nil, n == "after" { at = "end of \(name)" }
            if let at { given[n] = nil; if let own { rest[own] = nil }; if given["at"] == nil { given["at"] = .string(at) } } else if given[n] != nil { given[n] = .string(name) }
        }
        // "end": "end", "duration": 3 is the last three seconds. (Sound and pictures that go in a row begin where the row ends.)
        if given["at"] == nil, given["after"] == nil, given["before"] == nil, given["media"] == nil, given["how"] == nil, given["lane"] == nil, let e = given["end"], let d = given["duration"], let s = TimeText.read(d, rate: FrameRate(30), length: 0), s > 0 {
            if ["end", "theend"].contains(Easing.key(e.text ?? "")) { (given["at"], given["end"]) = (.string("end-\(s.tidy.short)"), nil) } else if let t = TimeText.read(e, rate: FrameRate(30), length: 0), t > s + 0.01 { (given["at"], given["end"]) = (.number((t - s).tidy), nil) }
        }
        guard given["at"] == nil, given["after"] == nil, given["before"] == nil else { return }
        func time(_ v: JSON) -> Bool { Read.number(v) != nil || ["start", "end", "beginning"].contains(Easing.key(v.text ?? "")) || v.text?.range(of: #"^\d+(:\d+)+(\.\d+)?$"#, options: .regularExpression) != nil }
        if let v = given["from"], time(v), let z = given["to"], time(z) { (given["at"], given["end"], given["from"], given["to"]) = (v, z, nil, nil) }
        else if let k = rest.keys.first(where: { Easing.key($0) == "from" }), let v = rest[k], time(v) { (given["at"], rest[k]) = (v, nil) }
        else if let v = given["position"], time(v) { (given["at"], given["position"]) = (v, nil) }
        else if let k = rest.keys.first(where: { Easing.key($0) == "position" }), let v = rest[k], time(v) { (given["at"], rest[k]) = (v, nil) }
        else if let k = rest.keys.first(where: { Finder.isClip($0) }), let v = rest[k]?.text, Stretch.isID(v) {
            (given["at"], rest[k]) = (.string("start of \(v)"), nil)
            // (A file has a length of its own.)
            if given["duration"] == nil, given["end"] == nil, given["media"] == nil { given["end"] = .string("end of \(v)") }
        }
    }

    /// The same for several clips, and for one that is called something: "clip": "c4, c6", "videos", "lane 1". That is from the start of the first of them to
    /// the end of the last, in the composition they are in. What changes or hides the picture (`apart`) leaves out a clip between them that nobody named.
    private static func spread(_ call: Call, apart: Bool = false) throws {
        guard !["at", "after", "before"].contains(where: call.has), let k = call.rest.keys.sorted().first(where: { Finder.isClip($0) || Easing.key($0) == "clips" }), let v = call.rest[k].map(Call.unpacked),
              !["", "all"].contains(Easing.key(v.text ?? v.strings?.joined() ?? "")) else { return }
        let p = try call.project(), told = call.warnings, isLong = ["duration", "end", "media"].contains(where: call.has)
        func put(_ a: String, _ z: String) {
            _ = call.takeRest { $0 == k }
            call.put(.string("start of \(a)"), as: "at")
            if !isLong { call.put(.string("end of \(z)"), as: "end") }
        }
        // (“The video” is all of it, and “on lane 2” is no time.)
        let isPlace = ["on", "above", "ontopof"].contains(Easing.key(k)) && ["lane", "track", "layer"].contains(Op.words(v.text ?? "").first ?? "")
        if let s = v.text, isPlace || (try? call.finder(p).time(.string("start of \(s)"))) != nil { call.hush(to: told); return put(s, s) }
        call.hush(to: told)
        let f = try call.finder(p), found = try f.clips(v), c = f.comp, named = Set(Titles.whole(found, c).map(\.id)), all = found.map { Titles.asOne($0, c) }.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        var parts: [(from: Clip, to: Clip)] = [], odd: [Clip] = []
        for x in all {
            guard let l = parts.last?.to else { parts = [(x, x)]; continue }
            let more = c.clips.filter { o in !named.contains(o.id) && o.enabled && o.kind.isVisual && ![.adjustment, .null].contains(o.kind) && !Timeline.isGap(o) && min(o.end, x.start) - max(o.start, l.end) > c.frame * 1.5 }
            odd += more.filter { o in !odd.contains { $0.id == o.id } }
            if apart, !isLong, !more.isEmpty { parts.append((x, x)) } else if x.end > l.end { parts[parts.count - 1].to = x }
        }
        guard let a = parts.first?.from, let z = parts.last?.to else { return }
        put(a.id, z.id)
        let who = Finder.some(odd, 4), them = odd.count == 1 ? "it" : "them"
        if parts.count > 1, let batch = Op.find("batch") {
            guard parts.count < 9 else { throw CommandError("\(Read.quoted(v)) is at \(parts.count) separate times, with other clips between them. For all of that time: \(call.again(call.rest.merging(["at": .number(a.start.tidy), "end": .number(z.end.tidy)]) { $1 })).") }
            let steps = parts.map { x in JSON.object(call.asked.merging(call.rest) { a, _ in a }.merging(["op": .string(call.op.name), "at": .string("start of \(x.from.id)"), "end": .string("end of \(x.to.id)")]) { $1 }) }
            throw Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": .array(steps)], note: (call.warnings + ["“\(k)” was read as the time. \(who) between them \(odd.count == 1 ? "wasn't" : "weren't") named, so nothing lies over \(them): there are \(parts.count) new clips instead of one."]).joined(separator: " "))
        }
        if a.id != z.id { call.warn(isLong ? "“\(k)” was read as the start: it begins with \(a.id), the first of them." : "“\(k)” was read as the time: from the start of \(a.id) to the end of \(z.id).\(odd.isEmpty ? "" : " That is over \(who) between them, too.")") }
    }

    /// A gradient "from" one color "to" another: both words are times for all else.
    @Sendable static func drawn(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        for (n, to) in [("at", "start_color"), ("end", "end_color")] { if let v = given[n], Settings.isColor(v) { (rest[to], given[n]) = (v, nil) } }
        if let v = rest.keys.first(where: { Easing.key($0) == "from" }), let c = rest[v], Settings.isColor(c) { (rest["start_color"], rest[v]) = (c, nil) }
        // (An effect that was asked for here goes on the clip and not over it.)
        if given["generator"]?.text.map({ Words.known($0, [.generator]) != nil }) ?? true { timed(&given, &rest) }
    }

    /// The same for clips that can move: "animation_in": "fade", "exit": "slide left" say how they arrive and leave.
    @Sendable static func placed(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        timed(&given, &rest)
        // "corner": "top right" is a place. (A number there is how round something is.)
        if given["position"] == nil, !rest.keys.contains(where: Setter.isPoint), let k = rest.keys.sorted().first(where: { ["corner", "anchor", "placement", "place", "gravity", "screenposition"].contains(Easing.key($0)) && rest[$0]?.text.flatMap(ParamSpec.namedSpot) != nil }) {
            rest["position"] = rest.removeValue(forKey: k)
        }
        // "out": "fadeOut: 2" is "fadeOut": 2.
        for (k, fade) in [("in", "fadeIn"), ("out", "fadeOut")] {
            guard let s = given[k]?.text, Easing.key(s).hasPrefix(Easing.key(fade)), case let d = s.drop(while: { !$0.isNumber }), !d.isEmpty else { continue }
            given[k] = nil
            if !rest.keys.contains(where: { Easing.key($0) == Easing.key(fade) }) { rest[fade] = .string(String(d)) }
        }
        let leaves: Set<String> = ["exit", "outro", "animationout", "outanimation", "animateout", "motionout", "exitanimation", "exitmotion", "leave", "transitionout"]
        let arrives: Set<String> = ["entrance", "entry", "intro", "animationin", "inanimation", "animatein", "motionin", "enteranimation", "entranceanimation", "entryanimation", "appear", "transitionin"]
        var ways: [String] = []
        for k in rest.keys.sorted() + ["in", "out"] {
            // ("in": 2 and "out": "end" are times; "out": "fadeOut" isn't.)
            let time = ["in", "out"].contains(k), out = k == "out" || leaves.contains(Easing.key(k))
            guard out || time || arrives.contains(Easing.key(k)), let s = (rest[k] ?? given[k])?.text, !time || !s.contains(where: \.isNumber) && !MotionWords.meant(s).isEmpty else { continue }
            rest[k] = nil
            if time { given[k] = nil }
            if !MotionWords.isNone(s) { ways.append(out && !Op.words(s).contains("out") ? s + " out" : s) }
        }
        if !ways.isEmpty { given["motion"] = .list((given["motion"].flatMap { Call.unpacked($0).strings } ?? []) + ways) }
    }

    /// "clips": [{"path": "a.mp4", "start": 0, "end": 3}, …]: a clip for each of them, one after the other.
    static func several(_ given: [String: JSON], _ rest: [String: JSON]) -> Detour? {
        guard let list = given["media"]?.array, list.contains(where: { $0.object != nil }), let op = Op.find("add_clip"), let batch = Op.find("batch") else { return nil }
        let starts = list.compactMap { $0.field("start", "start_time", "begin").flatMap(Read.number)?.value }
        // Starts that go on from clip to clip are places on the timeline; otherwise they are seconds of each file.
        let row = starts.count == list.count && zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 }
        let steps = list.map { j -> JSON in
            var o = given.merging(rest) { a, _ in a }
            o["media"] = nil
            for (k, v) in j.object ?? ["media": j] {
                let name = op.arg(k)?.name ?? k
                o[!row && name == "at" ? "in" : !row && name == "end" ? "out" : name] = v
            }
            o["op"] = "add_clip"
            return .object(o)
        }
        return Detour(op: batch, args: ["ops": .array(steps)], note: "A list of clips is an add_clip for each of them.")
    }

    /// Lines as drawing programs write them: x1, y1, x2, y2, or a start and an end that are places.
    @Sendable static func ends(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        placed(&given, &rest)
        for (to, x, y, time) in [("from", "x1", "y1", "at"), ("to", "x2", "y2", "end")] where given[to] == nil {
            if let a = rest.keys.first(where: { Easing.key($0) == x }), let b = rest.keys.first(where: { Easing.key($0) == y }), let p = rest[a], let q = rest[b] {
                (given[to], rest[a], rest[b]) = (.array([p, q]), nil, nil)
            } else if let v = given[time].map({ Call.unpacked($0) }), Read.numbers(v)?.count == 2, v.text?.contains(":") != true { (given[to], given[time]) = (v, nil) }
        }
    }

    /// Where a shape goes that was given by two ends: a line or an arrow from one to the other, everything else as the box between them.
    private static func stretch(_ k: inout Clip, isPlaced: Bool, _ call: Call, _ f: Finder) throws {
        guard call.has("from") || call.has("to"), let spec = k.spec("position") else { return }
        let line = ["line", "arrow"].contains(k.prop("shape").value.text), size = f.comp.size
        // A star has no ends. One place is where it goes, and beside a “position” some fill it in without a thought.
        func only(_ name: String) throws {
            guard let v = call[name] else { return }
            if !isPlaced { k.props["position"] = Prop(try Read.value(v, spec, old: spec.def, name: name, Read.Scene(frame: size), note: call.warn)) }
            call.warn("“from” and “to” are the ends of a line, and \(isPlaced ? "“position” says where this shape goes, so they were ignored" : "this shape has one place, so \(Read.quoted(v)) was taken as “position”").")
        }
        if !line, call["from"] == nil || call["to"] == nil { return try only(call.has("to") ? "to" : "from") }
        guard let a = call["from"], let b = call["to"] else { throw CommandError("“from” and “to” belong together: both ends of the line, like \"from\": \"20%, 80%\", \"to\": \"center\".") }
        let plain = [a, b].compactMap(Read.numbers).flatMap { $0 }
        // Beyond the edge when counted from the middle, so they count from the top left corner.
        let corner = !plain.isEmpty && plain.allSatisfy { ["", "px"].contains($0.unit) && $0.value >= 0 } && [a, b].compactMap(Read.numbers).contains { $0.count == 2 && ($0[0].value > size.x / 2 || $0[1].value > size.y / 2) }
        if corner { call.warn("“from” and “to” were counted from the top left corner of the frame. Pixels normally count from its middle, percent from the top left.") }
        func end(_ j: JSON, _ name: String) throws -> Vec2 {
            let p = try Read.value(j, spec, old: spec.def, name: name, Read.Scene(frame: size), note: corner ? { _ in } : call.warn).point
            return corner && Read.numbers(j) != nil ? p - size * 0.5 : p
        }
        let p = try end(a, "from"), q = try end(b, "to"), d = q - p, middle = (p + q) * 0.5
        if !line, d.length < 1 { return try only("from") }
        guard d.length >= 1 else { throw CommandError("“from” and “to” are the same place.") }
        k.props["shapeSize"] = Prop(.point(line ? Vec2(d.length.rounded(), 0) : Vec2(abs(d.x).rounded(), abs(d.y).rounded())))
        k.props["position"] = Prop(.point(Vec2(middle.x.rounded(), middle.y.rounded())))
        if line { let turn = atan2(d.y, d.x) * 180 / .pi; k.props["rotation"] = Prop(.number((turn * 10).rounded() / 10)) }
    }

    /// “duration”, or the time until “end”. A length that isn't given is the usual one, cut short where the video ends.
    static func length(_ call: Call, _ f: Finder, usual: Double, start: Double, clip: Bool = true) throws -> Double {
        if isAll(call), case let end = Edits.pictureEnd(f.comp) { return end > start + f.comp.frame ? end - start : usual }
        if let d = try f.length("duration") {
            // (The last ten seconds of a video that has four.)
            return start == 0 && f.comp.duration > f.comp.frame && d > f.comp.duration && Easing.key(call["at"]?.text ?? "").hasPrefix("end") ? f.comp.duration : d
        }
        // "end": "end" on an empty timeline is all of it.
        if let e = try f.moment("end"), e > start || Easing.key(call["end"]?.text ?? "") != "end" {
            if e > start { return e - start }
            // Nothing was said about its place, so an “end” before that is one from its own start.
            guard e > 0, !["at", "after", "before"].contains(where: call.has) else { throw CommandError("“end” (\(Show.time(e))) has to be after the start (\(Show.time(start))).") }
            call.warn("It begins at \(Show.time(start)), behind the others, so “end” \(Show.time(e)) was read as its length.")
            return e
        }
        let end = Edits.pictureEnd(f.comp)
        return clip && end - start > 0.7 ? min(usual, end - start) : usual
    }

    /// "duration": "end" or "full": for as long as there is something.
    static func isAll(_ call: Call) -> Bool {
        ["end", "theend", "totheend", "untiltheend", "untilend", "tillend", "rest", "therest", "remaining", "full", "fulllength", "all", "whole", "entire", "max"].contains(Easing.key(call["duration"]?.text ?? ""))
    }

    /// What was asked for as the movement of a new clip and is an effect or a look, like “glow”. (A shape has no other place to say it.)
    static func effect(_ motion: String, _ call: Call) -> (place: Words.Place, wanted: Effects.Wanted)? {
        let w = Effects.written(motion)
        guard !Track.isMeant(motion), SlowMotionWords.names[Easing.key(motion)] == nil, Easing.key(motion) != "slow" || !call.has("speed") else { return nil }
        do { _ = try Motion.preset(w.name); return nil } catch {
            if let e = error as? Elsewhere { return ["add_effect", "apply_look"].contains(e.place.command) ? (e.place, w) : nil }
            // “Strong glow” is a glow, too.
            let p = Effects.parted(w.name, w.preset, [.filter, .audio], call)
            return p.name == w.name ? nil : Words.place(p.name, except: "apply_motion").flatMap { $0.command == "add_effect" ? ($0, Effects.Wanted(name: p.name, settings: w.settings, preset: p.preset)) : nil }
        }
    }

    /// The effects and movements for a new clip. What is called an effect and is a movement is one, and the other way round. `theirs` are the settings beside
    /// the only effect that the clip doesn't have itself, as in {"effect": "glow", "settings": {"amount": 60}}, and a look, which is put on like an effect.
    private static func extras(_ more: [(name: String, value: JSON)], _ ids: [ID], _ call: Call, _ comp: ID, _ p: Project) throws -> (effects: [Effects.Wanted], moves: [String], theirs: Set<String>) {
        var list: [Effects.Wanted] = [], moves: [String] = [], more = more
        let look = call.op.arg("effect") == nil || seen(ids, comp, p).isEmpty ? nil : more.firstIndex { ["look", "grade", "colorgrade", "lut"].contains(Easing.key($0.name)) }.map { more.remove(at: $0) }
        for asked in call.op.arg("effect") != nil ? try Effects.wanted(call) : [] {
            var w = asked
            // (“Fade in 1s”: a movement, and how long it takes.)
            if case let t = MotionWords.timed(w.name), t.count == 1, let long = t[0].long, (try? Motion.preset(t[0].name)) != nil { w = Effects.Wanted(name: t[0].name, settings: w.settings, preset: w.preset); call.pace[Easing.key(w.name)] = long }
            if w.settings.isEmpty, w.preset == nil, call.op.arg("motion") != nil {
                do { _ = try Effects.def(w.name, [.filter, .audio], "effect", over: p.comp(comp)?.clip(ids[0])) } catch {
                    // (What comes with a call for this clip is that, and no movement: “flip” mirrors the picture.)
                    let place = (error as? Elsewhere)?.place, ready = place == nil && !"\(error)".contains("\"\(ids[0])\"") ? try? Motion.preset(w.name) : nil
                    if place?.command == "apply_motion" || ready != nil || SlowMotionWords.names[Easing.key(w.name)] == .opticalFlow {
                        moves.append(w.name)
                        if let n = place?.name ?? ready?.name { call.warn("“\(n)” is a motion, so “effect” was read as “motion”.") }
                        continue
                    }
                }
            }
            list.append(w)
        }
        if call.op.arg("motion") != nil {
            for n in try call.names("motion") {
                guard let e = effect(n, call) else { moves.append(n); continue }
                list.append(e.wanted)
                if call.written["motion"] != "effect" { call.warn("“\(e.place.name)” is \(e.place.what), so “motion” was read as “effect”.") }
            }
        }
        list = try list.map { Words.known($0.name, [.filter, .audio]) == nil && Words.look($0.name) != nil ? try Effects.over(.string($0.name), own: $0.settings, preset: $0.preset, call).put : $0 }
        moves = Motion.named(moves, note: call.warn)
        var theirs = Set([look?.name].compactMap { $0 }), grade = try look.flatMap { l in Words.noLook(l.value.text ?? "") ? nil : try Effects.over(l.value, call).put }
        let told = call.warnings, s = Setter(call: call, comp: comp), k = seen(ids, comp, p).first ?? ids[0]
        func take(_ x: (name: String, value: JSON), for w: inout Effects.Wanted) -> Bool {
            guard let d = Words.known(w.name, [.filter, .audio]), Settings.named(x.name, x.value, d) != nil else { return false }
            if w.settings[x.name] == nil { w.settings[x.name] = x.value }
            theirs.insert(x.name)
            return true
        }
        for x in more where grade != nil || list.count == 1 {
            var q = p
            do { _ = try s.set(k, x.name, x.value, in: &q); continue } catch { if !(error is UnknownProperty) { continue } }
            // (Beside a look and an effect “strength” is how much of the look.)
            if var g = grade, list.isEmpty || Easing.key(x.name) == "strength", take(x, for: &g) { grade = g } else if list.count == 1 { _ = take(x, for: &list[0]) }
        }
        call.hush(to: told)
        return ((grade.map { [$0] } ?? []) + list, moves, theirs)
    }

    /// What was asked of new clips and another command does, with the call for them.
    private static func offer(_ error: Error, _ ids: [ID]) -> String { "\(error)".replacingOccurrences(of: #""<the clip( after the cut)?>""#, with: "\"\(ids.joined(separator: ", "))\"", options: .regularExpression) }

    /// A transition belongs to the cut before a clip, and that is there only now: what puts it on is told, unless it is on.
    private static func cross(_ clips: [Clip], _ more: inout [(name: String, value: JSON)], _ call: Call) {
        guard !clips.isEmpty, let i = more.firstIndex(where: { Easing.key($0.name) == "transition" }) else { return }
        let v = more.remove(at: i).value, name = v.text ?? v.field("transition", "type", "name")?.text ?? ""
        let long = v.field("duration", "length") ?? more.firstIndex { ["transitionduration", "transitionlength"].contains(Easing.key($0.name)) }.map { more.remove(at: $0).value }
        let args: [String: JSON?] = ["clip": .string(clips.map(\.id).joined(separator: ", ")), "transition": .string(name), "duration": long, "side": clips.count > 1 ? "start" : nil]
        if ["", "none", "no", "cut"].contains(name.lowercased()) { return }
        do {
            let d = try Transitions.def(name)
            if clips.allSatisfy({ $0.transitionIn?.type == d.id }) { return }
            call.warn("“transition” isn't a property of a clip, so “\(name)” was left out. To put it on: \(Show.call("add_transition", .object(args.compactMapValues { $0 }))).")
        } catch { call.warn("\(error)") }
    }

    /// Those of the new clips that are seen.
    private static func seen(_ ids: [ID], _ comp: ID, _ p: Project) -> [ID] { ids.filter { p.comp(comp)?.clip($0)?.kind.isVisual ?? false } }

    /// Settings beyond the arguments go to the new clip, then movement and effects.
    static func finish(_ ids: [ID], _ more: [(name: String, value: JSON)], _ call: Call, _ comp: ID, in p: inout Project) throws {
        guard let first = ids.first else { return }
        var more = Setter.ordered(more)
        if let s = Track.taken(from: &more, try call.finder(p)) { call.warn(Track.tip(s, first)) }
        let x = try extras(more, ids, call, comp, p), seen = seen(ids, comp, p)
        more.removeAll { x.theirs.contains($0.name) }
        cross(seen.compactMap { p.comp(comp)?.clip($0) }, &more, call)
        if !more.isEmpty { try Setter(call: call, comp: comp).apply(more, to: ids, lenient: true, in: &p) }
        call.got = []
        /// “Freeze” is no effect but another command. What is offered is for this clip, so it has to be there.
        func keep(_ error: Error) throws {
            let said = offer(error, ids)
            guard ids.contains(where: { said.contains("\"\($0)") }) else { throw error }
            call.warn(said)
        }
        let fx = try x.effects.compactMap { w in
            do { return try (w.name == ChimeraFX.effect && !seen.isEmpty ? seen : ids).map { try Effects.add(w.name, w.settings, preset: w.preset, to: $0, comp, call, in: &p) }.first } catch { try keep(error); return nil }
        }
        // (On several clips each has an id of its own.)
        if !fx.isEmpty { call.got.append("has \(Read.list(fx.map { ids.count == 1 ? $0.text : $0.text.replacingOccurrences(of: " (\($0.id))", with: "").replacingOccurrences(of: "(\($0.id), ", with: "(") }))") }
        for n in x.moves {
            if Track.isMeant(n) { call.warn(Track.tip(n, first)); continue }
            // "slow motion" is no movement but how a video plays: at the speed that was given, or at half.
            if SlowMotionWords.names[Easing.key(n)] == .opticalFlow || Easing.key(n) == "slow" && call.has("speed") {
                try Setter(call: call, comp: comp).apply([("slowMotion", call.has("speed") ? true : 0.5)], to: ids, lenient: true, in: &p)
                continue
            }
            do {
                let said = try ids.map { try Motion.apply(n, to: $0, comp, duration: call.pace[Easing.key(n)], new: ids, call, in: &p) }
                if let s = said.first, !s.isEmpty { call.got.append(Motion.does(s)) }
            } catch { try keep(error) }
        }
    }

    /// Where the new clips are and what that did to the video.
    static func report(_ ids: [ID], _ call: Call, _ comp: ID, _ p: Project, title: String? = nil, extra: [String: JSON] = [:]) -> CommandResult {
        // (They are where they are, whichever composition was asked for.)
        let comp = p.comps.first { c in ids.contains { c.clip($0) != nil } }?.id ?? comp
        guard let c = p.comp(comp) else { return CommandResult("Done.") }
        let clips = ids.compactMap { c.clip($0) }
        // What a title says stands for it: it is what gets another color or other words.
        guard let first = (title != nil ? Titles.main(clips) : nil) ?? clips.first, let end = clips.map(\.end).max(), let start = clips.map(\.start).min() else { return CommandResult("Nothing was added.") }
        let lanes = clips.reduce(into: [Int]()) { if !$0.contains($1.lane) { $0.append($1.lane) } }, list = lanes.map { l in
            let row = clips.filter { $0.lane == l }
            return "\(row.prefix(30).map { "\($0.label) \(Show.span($0))" }.joined(separator: ", "))\(row.count > 30 ? "…" : "") on \(Show.lane(l))"
        }.joined(separator: "; ")
        var text: String
        if let title, clips.count > 1 {
            let parts = Titles.parts(first.id, c)
            text = "Added the title “\(title)” at \(Show.span(parts.map(\.start).min() ?? 0, end)). It is one title, made of \(Titles.ids(parts)) \(Titles.lanes(parts)): \(Titles.contents(parts)). Any of these ids places, animates or trims all of it."
        } else if let title { text = "Added the title “\(title)”: \(first.label) at \(Show.span(first)) on \(Show.lane(first.lane))." } else { text = clips.count == 1 ? "Added \(first.label) at \(Show.span(first)) on \(Show.lane(first.lane))." : "Added \(Read.count(clips.count, "clip")): \(list)." }
        let twice = clips.filter { $0.kind == .audio }.flatMap { Check.doubles(of: $0, c) }.filter { !ids.contains($0.id) }
        if !twice.isEmpty { call.warn("\(Finder.some(twice, 4)) \(twice.count == 1 ? "is" : "are") the same sound at the same time, so it is heard \(twice.count == 1 ? "twice" : "\(twice.count + 1) times") now. To keep only the new one: \(Show.call("delete_clips", ["clip": .string(twice.map(\.id).joined(separator: ", "))])).") }
        let pictures = Edits.pictureEnd(c)
        // (A song in the same call has nothing of what the pictures got.)
        let seen = clips.filter { $0.kind != .audio }, who = clips.count == 1 ? "It" : seen.isEmpty || seen.count == clips.count ? "Each" : seen.count == 1 ? seen[0].id : "Each picture"
        if title == nil, !call.got.isEmpty { text += " \(who) \(Read.list(call.got))." }
        text += " \(Editing.called(c, p)) is \(Show.time(c.duration)) long."
        // (The clip that plays a group stays as long as it was. Where it plays only a part of it, that is on purpose, but what is new may be meant to be seen.)
        if comp != p.main, case let uses = p.comps.flatMap(\.clips).filter({ $0.comp == comp }), uses.count == 1, case let g = uses[0], !g.reversed, !g.hasTimeCurve,
           case let shown = g.sourceIn + g.sourceDuration, shown < (c.clips.filter { k in !clips.contains { $0.id == k.id } }.map(\.end).max() ?? 0) - c.frame, case let late = clips.filter({ $0.end > shown + c.frame }), !late.isEmpty {
            call.warn("\(g.label) is still \(Show.seconds(g.duration)) long, so \(Show.ids(late.map(\.id))) \(late.count == 1 ? "isn't" : "aren't") \(late.allSatisfy { $0.kind == .audio } ? "heard" : "seen") \(late.allSatisfy { $0.start > shown - c.frame } ? "yet" : "to the end"). To make it longer: \(Show.call("set", ["clip": .string(g.id), "set": ["duration": .number(((c.duration - g.sourceIn) / g.speed).tidy)]])).")
        }
        if call.draft == nil {
            let music = clips.filter { $0.kind == .audio }
            if let s = music.lazy.compactMap({ Check.short($0, p, c) }).first { call.warn(s.line) } else if let k = music.last, k.end <= pictures + c.frame, let s = Tune.end(k, p, c) { call.warn(s) }
            // Pictures behind a song that ended with those before: from there on it would be silent.
            if music.isEmpty, clips.contains(where: { $0.lane == 0 && $0.kind.isVisual }), case let old = Timeline.lane(0, of: c).filter({ !ids.contains($0.id) }).map(\.end).max() ?? 0, old > 0,
               let s = c.clips.lazy.filter({ $0.kind == .audio && $0.end > old - 1 }).compactMap({ Check.short($0, p, c) }).first { call.warn(s.line) }
        }
        if call.has("volume"), let s = clips.lazy.compactMap(Tune.unheard).first { call.warn(s) }
        Effects.look(for: clips.flatMap(\.effects).map(\.id), p, comp, call)
        if call.op.arg("effect") != nil, let list = try? Effects.wanted(call) { Effects.noise(list.map(\.name), clips, p, call) }
        var d: [String: JSON] = ["clip": .string(first.id), "clips": .list(clips.map(\.id)), "start": .number(start.tidy), "end": .number(end.tidy), "lane": .num(first.lane)]
        d.merge(extra) { _, b in b }
        return CommandResult(text, data: .object(d))
    }

    // MARK: Media

    /// Who names a corner and no size means a small picture there: a logo, or a face. As large as the frame it would hide the video.
    private static func sized(_ ids: [ID], _ more: [(name: String, value: JSON)], _ call: Call, _ comp: ID, _ p: Project) -> [(name: String, value: JSON)] {
        let sizes: Set<String> = ["scale", "size", "width", "height", "zoom", "fit"]
        // (Twice the frame has no corner.)
        if let i = more.firstIndex(where: { Easing.key($0.name) == "size" }), let n = Read.number(more[i].value), n.unit == "px" || n.unit.isEmpty && n.value > 100, more.contains(where: { $0.value.text.flatMap(ParamSpec.namedSpot).map { $0.x != 50 || $0.y != 50 } ?? false }), ids.allSatisfy({ p.comp(comp)?.clip($0).map { [.video, .image].contains($0.kind) } ?? false }) {
            if n.unit.isEmpty { call.warn("“size” \(n.value.short) was read as \(n.value.short) px wide: in percent of the frame it would be larger than that.") }
            return more.enumerated().map { $0.offset == i ? ("width", .number(n.value)) : $0.element }
        }
        guard !call.has("fit"), !more.contains(where: { sizes.contains(Easing.key($0.name)) }), let word = more.first(where: { ["position", "pos", "place", "placement", "corner", "location"].contains(Easing.key($0.name)) })?.value.text,
              let c = p.comp(comp), case let f = Finder(project: p, comp: c, open: call.open, call: call), case let large = ids.compactMap(c.clip).filter({ Setter.fillsCorner($0, word, f.scene($0)) }), !large.isEmpty, large.count == ids.count else { return more }
        call.warn("No size was given, so \(large.count == 1 ? "\(large[0].label) is" : "\(Finder.some(large)) are") 32% large, to fit into the corner. For another size: \(Show.call("set", ["clip": .string(ids.joined(separator: ", ")), "set": ["scale": 20, "position": .string(word)]])).")
        return more + [("scale", 32)]
    }

    static func media(_ call: Call) throws -> CommandResult {
        try spread(call)
        let before = try call.project(), more = call.takeRest(), row = try call.finder(before)
        var items = try Media.sources(call["media"] ?? .null, call, row)
        if items.isEmpty { throw CommandError("There is nothing to add.") }
        // All of them are those that aren't there yet: nobody means to see everything twice.
        if ["all", "everything"].contains(Easing.key(call["media"]?.text ?? "")), case let used = Set(row.comp.clips.compactMap(\.media)), case let rest = items.filter({ !used.contains($0.id) }), rest.count < items.count {
            guard !rest.isEmpty else { return CommandResult("Nothing to add: all files of the project are on the timeline already\(Timeline.lane(0, of: row.comp).count > 1 ? ", and what is on the main lane plays one after the other" : ""). To have one of them a second time, name it. \(Show.call("export_video", ["project": .string(before.id)])) writes the video.") }
            call.warn("\(Read.list(items.filter { used.contains($0.id) }.map(\.label))) \(items.count - rest.count == 1 ? "is" : "are") on the timeline already, so only the rest was added.")
            items = rest
        }
        let until = try ended(items, call, row)
        // "duration": "3, 2, 4" for three files is one for each.
        let lengths = call["duration"].map(Read.several) ?? []
        if lengths.count > 1, lengths.count != items.count { throw CommandError("“duration” has \(lengths.count) lengths for \(Read.count(items.count, "file")). One is for all of them; otherwise each needs its own.") }
        if items.count == 1, more.isEmpty, let k = try there(items[0], call, row) {
            return stays(k)
        }
        // Pictures and a song in one call: one after the other are the pictures, and the song is under them.
        let sounds = items.contains { $0.kind != .audio } ? items.filter { $0.kind == .audio } : [], others = sounds.isEmpty ? items : items.filter { $0.kind != .audio }, notes = call.warnings.count
        let (ids, comp, new): ([ID], ID, Project) = try call.edit { p in
            var f = try call.finder(p)
            let comp = Spot.home(call, f).id, was = p
            // A small picture, one that shows what is below, or somebody cut out may well be meant to lie over the words.
            let hides = try !more.contains { ["scale", "size", "position", "pos", "opacity", "blend", "x", "y", "width", "height"].contains(Easing.key($0.name)) } && !Effects.wanted(call).contains { Words.known($0.name, [.filter])?.category == .key }
            let isPlaced = more.contains { ["scale", "size", "position", "pos", "x", "y", "width", "height"].contains(Easing.key($0.name)) }
            // Before a clip all of them end together, or it makes room for each. (Each can have a length of its own.)
            var long: Double?, next: ID?
            if call.has("before"), others.count > 1 {
                var q = p
                let told = call.warnings, asked = call["duration"], each = asked.map(Read.several) ?? []
                defer { if let asked { call.put(asked, as: "duration") }; call.hush(to: told) }
                next = try ["insert", nil].contains(Spot.way(call)) ? call["before"].flatMap { try? f.clip($0).id } : nil
                for (i, x) in items.enumerated() where others.contains(where: { $0.id == x.id && $0.path == x.path }) {
                    if each.count == items.count { call.put(each[i], as: "duration") }
                    let m = Edits.media(x, in: &q)
                    var k = Edits.clip(m, id: "", f.comp)
                    try source(&k, m, call, f)
                    long = (long ?? 0) + f.comp.snapToFrame(k.duration)
                }
            }
            // It fills the frame as it was done with the others that were there, or the bars are told.
            func frame(_ k: Clip, _ m: MediaItem, in p: inout Project) {
                var k = k
                let c = was.comp(comp) ?? f.comp, one = others.count == 1
                if !call.has("fit"), hasBars(k, m, c), let like = filled(c, p) {
                    let e = p.newID("e")
                    if like.fit == .fill, isCut(k, m, c, p) {
                        call.warn("\(k.label) is shown whole: filled like \(like.id), the \(Double(m.width) / Double(m.height) > c.size.x / c.size.y ? "sides" : "top and bottom") would be cut off. To fill the frame all the same: \(Show.call("set", ["clip": .string(k.id), "set": ["fit": "fill"]])).")
                        return
                    }
                    if like.fit == .fill { k.fit = .fill } else { k.blurBars(true, e) }
                    Edits.change(k.id, comp, in: &p) { $0.fit = k.fit; $0.effects = k.effects }
                    call.warn(like.fit == .fill ? "\(one ? "It fills" : "They fill") the frame like \(like.id) (“fit”: “fill”)." : "\(one ? "It has a blurred copy behind it" : "They have a blurred copy behind them") like \(like.id) (“fit”: “blur”).")
                }
                bars(k, m, before.comp(comp) ?? c, p, call)
            }
            var ids: [ID] = [], last: ID?, left = lengths.count > 1 ? Array(zip(items.map(\.id), lengths)) : []
            let asked = call["duration"]
            defer { if let asked { call.put(asked, as: "duration") } }
            func own(_ x: MediaItem) -> JSON? { left.firstIndex { $0.0 == x.id }.map { left.remove(at: $0).1 } }
            for x in others {
                if let l = own(x) { call.put(l, as: "duration") }
                let m = Edits.media(x, in: &p)
                var k = Edits.clip(m, id: p.newID("c"), f.comp)
                try source(&k, m, call, f)
                try volume(&k, m, call, f)
                if let s = try call.choice("fit", FitMode.allCases.map(\.rawValue) + ["blur"], also: ["cover": "fill", "crop": "fill", "contain": "fit", "blurred": "blur", "background": "blur"]) {
                    k.fit = FitMode(rawValue: s) ?? .fit
                    if s == "blur", m.kind != .audio { k.blurBars(true, p.newID("e")) }
                }
                var placed: Clip
                if let l = last, let was = p.comp(comp)?.clip(l) {
                    // The next ones follow the first, wherever that went.
                    k.lane = was.lane; k.start = was.end
                    let replaces = try Spot.way(call) == "overwrite" && !Spot.isBelow(m.kind == .audio ? .sound : .main, call.lane(f.comp), (call["after"] ?? call["before"]).flatMap { try? f.clip($0) })
                    let goesIn = next.flatMap { f.comp.clip($0) }.map { Titles.asOne($0, f.comp) }.map { $0.lane == k.lane && abs($0.start - k.start) < f.comp.frame / 2 } ?? false
                    if k.lane > 0, !call.has("lane"), !replaces, !goesIn, let c = p.comp(comp) { k.lane = max(k.lane, Edits.front(k.start, k.start + k.duration, p, c)) }
                    // (On other lanes than the main one nothing gives way, unless that was asked for: captions stay with their pictures.)
                    let free = try !goesIn && k.lane != 0 && (["connect", nil].contains(Spot.way(call)) || Timeline.isFree(k.lane, k.start, k.end, in: p.comp(comp) ?? f.comp))
                    placed = try replaces ? Spot.overwrite(k, call, f, in: &p) : p.edit(comp) { Timeline.place(k, free ? .free : .insert, in: &$0) } ?? k
                    if hides, m.kind != .audio, placed.lane != was.lane || !call.has("lane") { Spot.slideUnder(ids + [placed.id], from: call.has("lane") ? was.lane : 1, call.has("lane") ? .on : .front, call, comp, in: &p); placed = p.comp(comp)?.clip(placed.id) ?? placed }
                } else { placed = try Spot.place(k, m.kind == .audio ? .sound : .main, hides: hides && m.kind != .audio, long: long, call, f, in: &p) }
                last = placed.id
                ids.append(placed.id)
                if !isPlaced { frame(placed, m, in: &p) }
                // What is laid on top hides what is below; people mean that less often than it happens.
                if placed.lane > 0, m.kind != .audio, hides, p.comp(comp)?.lane(placed.lane).hidden != true, Timeline.lane(0, of: f.comp).contains(where: { $0.start < placed.end - 1e-6 && $0.end > placed.start + 1e-6 }) {
                    call.warn("\(placed.label) lies on top and hides the main lane from \(Show.time(placed.start)) to \(Show.time(placed.end)). For a small picture in the picture set “scale” and “position”; to put it between the other clips use \"how\": \"insert\".")
                }
                f = Finder(project: p, comp: p.comp(comp) ?? f.comp, open: call.open, call: call)
                placed = p.comp(comp)?.clip(placed.id) ?? placed
            }
            // (Several that were put over others took together what they did.)
            if ids.count > 1, try Spot.way(call) == "overwrite", let old = was.comp(comp) {
                call.hush(to: call.warnings.filter { w in !ids.contains { w.hasPrefix("\($0) replaced ") } })
                Edits.tellReplaced(old, p.comp(comp), by: ids.compactMap { p.comp(comp)?.clip($0) }, call)
            }
            try finish(ids, sized(ids, more, call, comp, p), call, comp, in: &p)
            // (With a size or a place of its own it has no bars. 100 % in the middle is what it has anyway.)
            if isPlaced { for id in ids { if let k = p.comp(comp)?.clip(id), k.prop("scale").value.point == Vec2(100, 100), k.prop("position").value.point == .zero, let m = p.item(k.media) { frame(k, m, in: &p) } } }
            // A small picture is a logo, or one in the picture. In the row it is seen after the video, over nothing.
            if isPlaced, !["at", "lane", "after", "before", "how", "end"].contains(where: call.has), let old = was.comp(comp), case let end = Edits.pictureEnd(old), end > 0, let c = p.comp(comp), case let new = ids.compactMap(c.clip), new.allSatisfy({ k in
                k.lane == 0 && k.start > end - c.frame && Sizing.box(k, p, c, at: k.start + k.duration / 2).map { $0.max.x - $0.min.x < c.size.x * 0.9 && $0.max.y - $0.min.y < c.size.y * 0.9 } ?? false
            }), let k = new.first {
                let one = new.count == 1, all = one && k.kind == .image && (call["duration"].map { Read.number($0) == nil } ?? true)
                let over = all ? Show.call("set", ["clip": .string(k.id), "set": ["start": 0, "lane": 1, "duration": .number(end.tidy)]]) : Show.call("move", ["clip": .string(ids.joined(separator: ", ")), "to": 0, "lane": 1])
                call.warn("\(one ? "It comes" : "They come") after the other pictures and \(one ? "doesn't lie" : "don't lie") over them. To lay \(one ? "it" : "them") over \(all ? "all of the video" : "the video from its start on"): \(over).")
            }
            // The same once more on top of itself: nobody sees it, and a song is only louder. (On another lane it is meant, unless its lane was taken.)
            if items.count == 1, let k = p.comp(comp)?.clip(ids[0]), k.lane != 0 || call.has("at"), case let lane = try call.lane(f.comp),
               let o = was.comp(comp)?.clips.first(where: { twice($0, k) && (lane == nil || lane == $0.lane || lane != k.lane) }) { p = was; return (([o.id], comp, p), "") }
            if let was = before.comp(comp) { Spot.room(for: ids.count, since: was, call, in: p) }
            if !sounds.isEmpty { ids += try lay(sounds, under: ids, more, own, call, comp, in: &p) }
            return ((ids, comp, p), items.count == 1 ? "Add “\(items[0].name)”" : "Add \(items.count) clips")
        }
        if items.count == 1, let k = before.comp(comp)?.clip(ids[0]) { call.unsay(after: notes); return stays(k) }
        let used = ids.compactMap { new.comp(comp)?.clip($0)?.media }
        // Who starts all over instead of going on finds everything twice at the end.
        if call.draft == nil, ids.count == 1, let c = new.comp(comp), let k = c.clip(ids[0]), k.kind.isVisual,
           case let all = c.clips.filter({ $0.id != k.id && $0.media == k.media && $0.lane == k.lane && abs($0.sourceIn - k.sourceIn) < 0.1 && abs($0.sourceDuration - k.sourceDuration) < 0.1 }), let o = all.first {
            call.warn(all.count == 1 ? "This part of \(items[0].label) is on the timeline twice now: \(o.id) at \(Show.span(o)) was there before. If that one is enough: undo, and go on with \(o.id)."
                : "This part of \(items[0].label) is on the timeline \(all.count + 1) times now: \(Show.ids(all.map(\.id))) were there before. If they are enough: undo, and go on with them.")
        } else if call.draft == nil, ids.count == 1, let c = new.comp(comp), let k = c.clip(ids[0]), k.kind == .video, let o = Timeline.neighbor(k, after: false, in: c), o.media == k.media, o.speed == k.speed, abs(o.sourceIn - k.sourceIn) < 0.05, o.duration > k.duration + 0.2 {
            // The whole file came first, and then the three seconds of it that were wanted.
            call.warn("\(o.id) right before it is the same file from the same second on, \(Show.seconds(o.duration)) of it. If \(o.id) was only to be that short: undo, then \(Show.call("trim", ["clip": .string(o.id), "duration": .number(k.duration.tidy)])).")
        }
        // "start": 3, "end": 5: in the row it can't be at that time, and those seconds of the file may have been meant.
        if ids.count == 1, items.count == 1, call.has("at"), call.has("end"), !["in", "out", "duration"].contains(where: call.has), let c = new.comp(comp), let k = c.clip(ids[0]), k.lane == 0, c.magnetic, k.kind == .video, k.sourceIn == 0,
           let a = Read.number(call["at"] ?? .null)?.value, let b = Read.number(call["end"] ?? .null)?.value, a > 0, b > a, abs(k.start - a) > c.frame, let m = new.item(k.media), b <= m.duration + c.frame {
            call.warn("\(k.id) shows the first \(Show.seconds(k.duration)) of the file.\(call.otherwise("For its seconds \(a.tidy.short) to \(b.tidy.short)", Show.call("add_clip", ["media": call["media"] ?? .string(m.id), "in": .number(a.tidy), "out": .number(b.tidy)]), made: ids))")
        }
        if let u = until, let k = new.comp(comp)?.clip(ids[0]) {
            call.warn("“end” is a time on the timeline: \(k.id) plays from \(Show.time(u.a)) of its file until \(Show.time(k.end)) of the video.\(u.part ? call.otherwise("For \(Show.time(u.a)) to \(Show.time(u.b)) of the file", call.again(Dictionary(more.map { ($0.name, $0.value) }) { a, _ in a }.merging(["out": .number(u.b.tidy), "end": .null]) { $1 }), made: ids) : "")")
        }
        if let c = new.comp(comp) { tellLength(ids, more, call, c, new) }
        var r = report(ids, call, comp, new, extra: ["media": .string(used.first ?? "")])
        if let c = new.comp(comp), let s = ids.lazy.compactMap({ c.clip($0) }).compactMap({ SlowMotionWords.tip($0, new, c) }).first { r.message += " \(s)." }
        // How much of each was asked for is easily forgotten in a list. (No number here: it was taken for the one that is wanted.)
        if call.draft == nil, !["duration", "in", "out", "end"].contains(where: call.has), let c = new.comp(comp), case let films = ids.compactMap({ c.clip($0) }).filter({ $0.kind == .video }), films.count > 1, case let long = films.reduce(0, { $0 + $1.duration }), long > 8 {
            r.message += "\nEach plays from start to end, \(Show.seconds(long)) together. For only some seconds of each: \(Show.call("trim", ["clip": .string(films.map(\.id).joined(separator: ", ")), "duration": "<seconds>"]))."
        }
        return r
    }

    /// "from": 2, "to": 6 is a part of the file. “end” beside “in” is on the timeline, unless the clip would begin after that, or its file has less than
    /// that to show: then it is a second of the file as well. Not nil when it is on the timeline; `part` when it could be one of the file.
    private static func ended(_ items: [MediaItem], _ call: Call, _ f: Finder) throws -> (a: Double, b: Double, part: Bool)? {
        guard call.has("in"), call.has("end"), !["at", "out", "duration"].contains(where: call.has), Easing.key(call["end"]?.text ?? "") != "end", let m = items.first(where: { $0.kind != .image && $0.duration > 0 }) else { return nil }
        let rate = m.fps > 0 ? FrameRate(m.fps) : f.comp.rate
        guard let a = Finder.second(call["in"] ?? 0, rate: rate, length: m.duration), let b = Finder.second(call["end"] ?? 0, rate: rate, length: m.duration) else { return nil }
        let start = try Spot.begin(m.kind == .audio ? .sound : .main, call, f), part = a < b && b <= m.duration + 0.02, end = call.written["end"] == "to" ? nil : try f.moment("end")
        guard let e = end, !part || items.count == 1 && e > start && e - start < m.duration - a + f.comp.frame else {
            if end != nil { call.warn("“end” was read as “out” here: \(Show.time(a)) to \(Show.time(b)) of the file.") }
            call.take("end", as: "out")
            return nil
        }
        return e > start ? (a, b, part) : nil
    }

    /// “out” beside a length in seconds: where one of the two didn't count, or how both were read.
    private static func tellLength(_ ids: [ID], _ more: [(name: String, value: JSON)], _ call: Call, _ c: Comp, _ p: Project) {
        guard call.has("out"), let name = ["duration", "end"].first(where: call.has), Read.number(call[name] ?? .null) != nil else { return }
        for k in ids.compactMap({ c.clip($0) }) where k.kind.hasSourceTime {
            guard let m = p.item(k.media), let o = Finder.second(call["out"] ?? .null, rate: m.fps > 0 ? FrameRate(m.fps) : c.rate, length: m.duration) else { continue }
            let end = k.sourceIn + k.sourceDuration, out = min(o, m.duration), plays = ids.count == 1 ? ": \(k.id) plays \(Show.span(k.sourceIn, end)) of the file" : ""
            if abs(end - out) < c.frame * max(1, k.speed) * 1.01 {
                if k.sourceIn > 0, !call.has("in") { call.warn("“out” and “duration” were read as the \(Show.seconds(k.sourceDuration)) before \(Show.time(out)) of the file.") }
                continue
            }
            let other = call.again(Dictionary(more.map { ($0.name, $0.value) }) { a, _ in a }.merging(["duration": .null, "end": .null]) { $1 })
            return call.warn("“\(name)” and “out” say different things, so “out” was left out\(plays).\(ids.count == 1 && out > k.sourceIn ? call.otherwise("For \(Show.span(k.sourceIn, out)) of it", other, made: ids) : "")")
        }
    }

    private static func volume(_ k: inout Clip, _ m: MediaItem, _ call: Call, _ f: Finder) throws {
        guard let v = call["volume"] else { return }
        guard k.kind.hasAudio else { return call.warn("\(m.label) is a picture: “volume” does nothing there.") }
        k.props["volume"] = Prop(try Read.value(v, ClipProps.audio[0], old: 100, f.scene(k), note: call.warn))
    }

    /// Sound that comes in one call with pictures: under them, and at most until they end, several one after the other. What was said about
    /// places and lengths is about the pictures.
    private static func lay(_ sounds: [MediaItem], under row: [ID], _ more: [(name: String, value: JSON)], _ length: (MediaItem) -> JSON?, _ call: Call, _ comp: ID, in p: inout Project) throws -> [ID] {
        let f = Finder(project: p, comp: p.comp(comp) ?? p.mainComp, open: call.open, call: call), clips = row.compactMap { f.comp.clip($0) }, own = more.filter { ["fadein", "fadeout", "pan", "muted"].contains(Easing.key($0.name)) }
        guard var at = clips.map(\.start).min(), let end = clips.map(\.end).max() else { return [] }
        // The first sound of a video is under all of it, as when it comes alone.
        if !["at", "after", "before"].contains(where: call.has), !f.comp.clips.contains(where: { $0.kind == .audio }) { at = 0 }
        let first = at
        var ids: [ID] = []
        for x in sounds {
            // (One that is left out is in the project all the same, and has an id to add it by.)
            let m = Edits.media(x, in: &p)
            guard at < end - f.comp.frame else {
                call.warn("\(m.label) was left out, because the pictures end before it would begin. To hear both together: \(f.offer("add_clip", ["media": .string(m.id), "at": .number(first.tidy)])).")
                continue
            }
            var k = Edits.clip(m, id: p.newID("c"), f.comp)
            try volume(&k, m, call, f)
            if let l = length(x), let t = TimeText.read(l, rate: f.comp.rate, length: k.duration), t > 0 { k.duration = max(f.comp.frame, f.comp.snapToFrame(min(k.duration, t))) }
            k.start = at
            while !Timeline.isOpen(k.lane, in: f.comp) { k.lane -= 1 }
            let over = k.end - end
            if over > f.comp.frame { k.duration = f.comp.snapToFrame(end - at); call.warn("\(m.label) ends with the pictures; the file goes on for \(Show.seconds(over)).") }
            let placed = p.edit(comp) { Timeline.place(k, .free, in: &$0) } ?? k
            if !own.isEmpty { try Setter(call: call, comp: comp).apply(own, to: [placed.id], lenient: true, in: &p) }
            ids.append(placed.id)
            at = placed.end
        }
        return ids
    }

    /// The clip that is there already when the same part of the same file is to go to the same place once more: a call that was repeated, or somebody
    /// who begins all over again.
    private static func there(_ file: MediaItem, _ call: Call, _ f: Finder) throws -> Clip? {
        guard let at = try f.moment("at"), !["after", "before", "volume", "effect"].contains(where: call.has), Motion.named(try call.names("motion")).isEmpty else { return nil }
        // (Named by its file it has no id here. One in a temporary folder is known by the copy that was kept of it.)
        let m = file.id.isEmpty ? f.project.media.first { $0.path == file.path } ?? file : file
        let near = f.comp.clips.filter { $0.media != nil && $0.media == m.id && abs($0.start - at) < f.comp.frame / 2 }
        guard !near.isEmpty else { return nil }
        var k = Edits.clip(m, id: "", f.comp)
        try source(&k, m, call, f)
        let lane = try call.lane(f.comp)
        return near.first { (lane == nil || $0.lane == lane) && $0.speed == k.speed && !$0.reversed && abs($0.sourceIn - k.sourceIn) < 0.02 && abs($0.duration - k.duration) < 0.05 }
    }

    private static func stays(_ k: Clip) -> CommandResult {
        CommandResult("Nothing was added: \(k.label) is there already, at \(Show.span(k)) on \(Show.lane(k.lane)). Go on with \(k.id).",
                      data: ["clip": .string(k.id), "clips": .list([k.id]), "start": .number(k.start.tidy), "end": .number(k.end.tidy), "lane": .num(k.lane), "media": .str(k.media)])
    }

    /// Whether they are the same part of the same file at the same time, with the same settings.
    private static func twice(_ a: Clip, _ b: Clip) -> Bool {
        guard a.id != b.id, abs(a.start - b.start) < 0.02, abs(a.duration - b.duration) < 0.02 else { return false }
        // (As they are saved: times are rounded then.)
        func plain(_ k: Clip) -> JSON {
            var k = k
            (k.id, k.name, k.color, k.notes, k.lane, k.start, k.duration) = ("", "", nil, nil, 0, 0, 0)
            for i in k.effects.indices { k.effects[i].id = "" }
            return JSON.from(k)
        }
        return plain(a) == plain(b)
    }

    /// The part of the file a clip plays, from “in”, “out”, “duration”, “end” and “speed”.
    private static func source(_ k: inout Clip, _ m: MediaItem, _ call: Call, _ f: Finder) throws {
        let c = f.comp
        guard m.kind != .image, m.duration > 0 else {
            // (Without a place it comes after the others, where nothing ends yet.)
            k.duration = try isAll(call) && !call.has("at") ? 5 : length(call, f, usual: 5, start: try Spot.begin(.main, call, f), clip: false)
            if call.has("in") || call.has("out") || call.has("speed") { _ = (call["in"], call["out"], call["speed"]); call.warn("\(m.label) is a picture: “in”, “out” and “speed” do nothing there; use “duration”.") }
            return
        }
        func at(_ arg: String) throws -> Double? {
            guard let j = call[arg] else { return nil }
            guard let t = Finder.second(j, rate: m.fps > 0 ? FrameRate(m.fps) : c.rate, length: m.duration) else { throw CommandError("“\(arg)” is a time in the file (\(Show.time(m.duration)) long), not \(Read.quoted(j)).") }
            guard t >= 0 else { throw CommandError("“\(arg)” counts from the start of the file, so it can't be less than 0.") }
            return t
        }
        k.speed = try call["speed"].map { try Setter.speed($0, note: call.warn) } ?? 1
        k.sourceIn = try at("in") ?? 0
        guard k.sourceIn < m.duration - 0.01 else {
            // Taken for the place on the timeline: “in” 6 and “out” 11 of a file of 5 seconds. (“out” before that, like "end", is a second of the file.)
            let end = try at("out"), from = k.sourceIn
            if !f.comp.clips.isEmpty, !call.has("at"), let d = call.handed(to: "add_clip", without: "in", ["at": .number(from)].merging(end.map { $0 > from ? ["duration": .number($0 - from), "out": .null] : [:] } ?? [:]) { a, _ in a },
                                                                         "“in” and “out” are seconds of the file, and \(m.label) is only \(Show.time(m.duration)) long. So \(Show.time(from)) was taken as its place on the timeline (“at”).") { throw d }
            throw CommandError("“in” is \(Show.time(from)), but \(m.label) is only \(Show.time(m.duration)) long.")
        }
        var out = try at("out") ?? m.duration
        if out > m.duration + 0.02 { call.warn("\(m.label) is only \(Show.time(m.duration)) long, so it plays to its end."); out = m.duration }
        guard out > k.sourceIn else { throw CommandError("“out” (\(Show.time(out))) has to be after “in” (\(Show.time(k.sourceIn))).") }
        k.duration = (out - k.sourceIn) / k.speed
        if call.has("duration") || call.has("end") {
            // Sound ends with the picture, a film with itself.
            let start = try Spot.begin(m.kind == .audio ? .sound : .main, call, f), video = ["video", "picture", "timeline"].contains(Easing.key(call["duration"]?.text ?? "")) || isAll(call) && m.kind == .audio && Edits.pictureEnd(c) > start
            let want = video ? min(isAll(call) ? k.duration : .infinity, max(c.frame, Edits.pictureEnd(c) - start)) : isAll(call) ? k.duration : try length(call, f, usual: k.duration, start: start)
            // ("out": 5, "duration": 2 are the two seconds before that.)
            if call.has("out"), !["in", "at", "end"].contains(where: call.has), Read.number(call["duration"] ?? .null) != nil, out < m.duration - c.frame { k.sourceIn = max(0, out - want * k.speed) }
            let room = (m.duration - k.sourceIn) / k.speed
            if want > room + c.frame * 0.6 {
                let slow = room * k.speed / want, more = slow < 0.4 ? "\(m.kind == .audio ? "Add it once more, or something else," : "Add something else") to fill the rest." : m.kind == .audio ? "" : "Slower it would fill all of it: set with “speed”: \(((slow * 100).rounded(.down) / 100).short)."
                call.warn("\(m.label) has only \(Show.seconds(room)) from there\(k.speed == 1 ? "" : " at \(k.speed.short)× speed"), so the clip is that long and not \(Show.seconds(want)). \(more)".trimmingCharacters(in: .whitespaces))
            }
            k.duration = min(want, room)
        }
        // Whole frames, but never past the end of the file.
        let frames = c.rate.nearestFrame(k.duration), full = (m.duration - k.sourceIn) / k.speed
        k.duration = c.rate.time(ofFrame: max(1, c.rate.time(ofFrame: frames) > full + 0.001 ? c.rate.frame(at: full) : frames))
    }

    /// Tells about bars at the sides, which few people want.
    private static func bars(_ k: Clip, _ m: MediaItem, _ c: Comp, _ p: Project, _ call: Call) {
        guard !call.has("fit"), let s = barsNote(k, m, c, p) else { return }
        // In a batch a later step often takes care of it.
        if let d = call.draft { d.bars.append((c.id, k.id)) } else { call.warn(s) }
    }

    private static func hasBars(_ k: Clip, _ m: MediaItem, _ c: Comp) -> Bool {
        m.width > 0 && k.fit == .fit && !k.blursBars && k.lane == 0 && abs(Double(m.width) / Double(m.height) / (c.size.x / c.size.y) - 1) > 0.03
    }

    /// Whether filling the frame like the others would take away what has to be seen: a logo has clear parts, and of other pictures more than a third
    /// would be gone, and more than of those.
    private static func isCut(_ k: Clip, _ m: MediaItem, _ c: Comp, _ p: Project) -> Bool {
        func lost(_ m: MediaItem?) -> Double { m.flatMap { m in m.width > 0 && m.height > 0 ? Double(m.width) / Double(m.height) / (c.size.x / c.size.y) : nil }.map { 1 - min($0, 1 / $0) } ?? 0 }
        return Check.isClear(k, p) || lost(m) > max(1 / 3.0, 0.15 + (Timeline.lane(0, of: c).filter { $0.fit == .fill }.map { lost(p.item($0.media)) }.max() ?? 0))
    }

    /// A clip on the main lane that was made to fill the frame, when at least half of them were: cut off, or with a soft copy behind it.
    private static func filled(_ c: Comp, _ p: Project) -> Clip? {
        let all = Timeline.lane(0, of: c).filter { [.video, .image].contains($0.kind) }, full = all.filter { $0.fit == .fill }
        if let k = full.last, full.count * 2 >= all.count { return k }
        // (Those that have no bars don't need one.)
        let odd = all.filter { $0.blursBars || Structure.hasBars($0, p, c) }, soft = odd.filter(\.blursBars)
        return soft.count * 2 >= odd.count ? soft.last : nil
    }

    /// What there is to say about a clip that leaves bars in the frame.
    static func barsNote(_ k: Clip, _ m: MediaItem, _ c: Comp, _ p: Project) -> String? {
        guard hasBars(k, m, c) else { return nil }
        let a = Double(m.width) / Double(m.height), b = c.size.x / c.size.y
        // (Said once. Who adds clip after clip needs to do something about it at the end.)
        if Timeline.lane(0, of: c).contains(where: { o in o.id != k.id && [.video, .image].contains(o.kind) && Structure.showsBars(o, p, c) }) { return "\(k.label) has bars \(a > b ? "above and below" : "at the sides") like the others. For all at once, when the clips are there: fit_media {} puts blurred copies behind them, fit_media {\"style\": \"crop\"} fills the frame." }
        return "\(k.label) (\(m.width)×\(m.height)) has another shape than the frame, so there are bars \(a > b ? "above and below" : "at the sides"). To fill the frame: \(Show.call("set", ["clip": .string(k.id), "set": ["fit": "fill"]])). For a blurred copy behind it: \(Show.call("fit_media", ["clip": .string(k.id)]))."
    }

    // MARK: Text, shapes, colors

    static func text(_ call: Call) throws -> CommandResult {
        let given = try call.text("text") ?? "", words = Read.plain(given), isBold = given.range(of: #"(?is)^\s*<(b|strong)>((?!</\1).)*</\1>\s*$"#, options: .regularExpression) != nil
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CommandError("“text” is empty: what should it say?") }
        try Missing.words([words])
        try spread(call)
        var more = call.takeRest()
        for a in ["position", "size", "color", "font"] { if let v = call[a] { more.append((a, v)) } }
        more = Setter.ordered(more)
        if Read.untagged(given) != given {
            let all = isBold && !more.contains { ["bold", "weight"].contains(Easing.key($0.name)) }
            if all { more.append(("weight", 800)) }
            call.warn("Tags like <b> aren't shown: a text has one look all through.\(all ? " All of it is bold." : " For bold letters: “weight”: 800.")")
        }
        if let (k, same) = try there(words, more, call) {
            let p = try call.project(), c = try call.finder(p).comp
            return CommandResult("Nothing was added: \(k.label) \(same ? "is there already, at \(Show.span(k)), and looks like that." : "says that already, at \(Show.span(k)). For a second one say where or when, with “position” or “at”.")\(unseen(k, c, p))\n\(changes(k))", data: ["clip": .string(k.id), "clips": .list([k.id])])
        }
        let (id, comp, new): (ID, ID, Project) = try call.edit { p in
            let f = try call.finder(p)
            var k = Clip(id: p.newID("c"), kind: .text, name: Clip.title(saying: words), duration: try length(call, f, usual: 4, start: try Spot.begin(.above, call, f)))
            k.props["text"] = Prop(.text(words))
            if f.comp.unit != 1 { k.props["size"] = Prop(.number((96 * f.comp.unit).rounded())) }
            k = try Spot.place(k, .above, call, f, in: &p)
            let theirs = try extras(more, [k.id], call, f.comp.id, p).theirs
            func isLate(_ n: String) -> Bool { theirs.contains(n) || Easing.key(n) == "position" || Easing.key(n).hasPrefix("transition") }
            let last = more.filter { isLate($0.name) }
            try Setter(call: call, comp: f.comp.id).apply(more.filter { !isLate($0.name) }, to: [k.id], lenient: true, in: &p)
            fitText(k.id, f.comp.id, sized: call.has("size"), call, in: &p)
            let placed = last.contains { Easing.key($0.name) == "position" } || p.comp(f.comp.id)?.clip(k.id)?.props["position"] != nil
            try finish([k.id], last, call, f.comp.id, in: &p)
            if !placed { Titles.dodge([k.id], f.comp.id, call, in: &p) }
            Spot.room(since: f.comp, call, in: p)
            return ((k.id, f.comp.id, p), "Add text “\(Clip.title(saying: words))”")
        }
        if let c = new.comp(comp), let k = c.clip(id) {
            // (Other words over the old ones are most often the new ones: a translation, a corrected name.)
            let twin = again(k, words, c, call, elsewhere: more.contains { ["position", "pos", "x", "y", "place", "location", "xy"].contains(Easing.key($0.name)) }), own = Set(twin.map { o in [o.id] + Titles.parts(o.id, c).map(\.id) } ?? [])
            let under = Check.crossing(k, new, c, except: own).first
            // Bare words at the time of others stand beside them; a translation was to stand in their place. (With a size, a color or a place they are something of their own.)
            if more.isEmpty, twin == nil, under == nil, !["motion", "lane", "effect"].contains(where: call.has), case let there = c.clips.filter({ $0.id != id && Check.isText($0, c) && min($0.end, k.end) - max($0.start, k.start) > max($0.duration, k.duration) * 0.9 && !Check.isBehind($0, new, c, except: id) }), there.count == 1, Titles.parts(there[0].id, c).isEmpty {
                call.warn("\(there[0].label) is there at the same time.\(call.otherwise("If the new words were to take its place", Show.call("set", ["clip": .string(there[0].id), "set": ["text": .string(words)]]), made: [id]))")
            }
            Check.overlaps(k, new, c, except: own).forEach { s in call.warn(s + (under.map { $0.says == words ? "" : call.otherwise("If it was to take the place of \($0.id)", Show.call("set", ["clip": .string($0.id), "set": ["text": .string(words)]]), made: [id]) } ?? "")) }
        }
        return report([id], call, comp, new)
    }

    /// Text that is there already with the same words and the same looks, and whether at the same time. Once more over itself it would be no other
    /// picture. Is it only on screen for a part of that time, then "fade the text out" began with adding it once more, and once more.
    private static func there(_ words: String, _ more: [(name: String, value: JSON)], _ call: Call) throws -> (Clip, same: Bool)? {
        let now = try call.project(), f = try call.finder(now), s = Setter(call: call, comp: f.comp.id), told = call.warnings
        // Words alone, that are there at another time: nobody said that they should be seen twice.
        if more.isEmpty, !["at", "after", "before", "duration", "end", "motion", "lane", "effect"].contains(where: call.has), let k = f.comp.clips.filter({ $0.kind == .text && $0.prop("text").value.text == words && Titles.parts($0.id, f.comp).isEmpty }).min(by: { $0.start < $1.start }) { return (k, false) }
        let at = try Spot.begin(.above, call, f), end = at + (try length(call, f, usual: 4, start: at)), eps = f.comp.frame
        let near = f.comp.clips.filter { $0.kind == .text && $0.prop("text").value.text == words && Titles.parts($0.id, f.comp).isEmpty
            // (A second more at the end of a long one is a time of its own.)
            && (abs($0.start - at) < eps || min($0.end, end) - max($0.start, at) > max(eps, min($0.duration, end - at) * 0.5)) }
        let lane = try call.lane(f.comp)
        func same(_ k: Clip) -> Bool { abs(k.start - at) < eps / 2 && abs(k.end - end) < 0.05 }
        /// Whether all of it changes nothing: that is how it looks already. Bare, it is without the movements first: the keyframes of a shake
        /// stand where its place was given.
        func fits(_ k: Clip, _ more: [(name: String, value: JSON)], _ ways: [String], bare: Bool) -> Bool {
            var p = now
            if bare { Edits.change(k.id, f.comp.id, in: &p) { x in for w in ways { if let m = try? Motion.preset(w) { MotionPreset.remove(m.group, from: &x, comp: f.comp, size: Sizing.natural(k, now, f.comp)) } } } }
            // (A fade it has already changes nothing, though it is put on once more, and neither does a movement. As they are saved: times are rounded then.)
            guard more.allSatisfy({ x in do { _ = try s.set(k.id, x.name, x.value, in: &p); return true } catch { return false } }) else { return false }
            return ways.allSatisfy { (try? Motion.apply($0, to: k.id, f.comp.id, duration: call.pace[Easing.key($0)], call, in: &p)) != nil } && p.comp(f.comp.id)?.clip(k.id).map { JSON.from($0) == JSON.from(k) } ?? false
        }
        /// Whether it has this effect. (With settings it is only the same with these.)
        func has(_ w: Effects.Wanted, _ k: Clip) -> Bool {
            if w.settings.isEmpty, w.preset == nil { return k.effects.contains { $0.type == Words.known(w.name, [.filter])?.id } }
            var p = now
            return (try? Effects.add(w.name, w.settings, preset: w.preset, once: true, to: k.id, f.comp.id, call, in: &p))?.text == ""
        }
        for k in near.filter(same) + near.filter({ !same($0) }) {
            // (“Strength” beside a look is said of the one that comes with it, as it was the first time.)
            var bare = now
            Edits.change(k.id, f.comp.id, in: &bare) { $0.effects.removeAll { $0.type == ChimeraFX.effect } }
            let x = try extras(more, [k.id], call, f.comp.id, bare), own = more.filter { !x.theirs.contains($0.name) && !Easing.key($0.name).hasPrefix("transition") }
            guard lane == nil || lane == k.lane, k.blend == .normal || more.contains(where: { ["blend", "blendmode"].contains(Easing.key($0.name)) }), fits(k, own, x.moves, bare: false) || !x.moves.isEmpty && fits(k, own, x.moves, bare: true), x.effects.allSatisfy({ has($0, k) }) else { continue }
            call.hush(to: told)
            var cut = more
            cross([k], &cut, call)
            return (k, same(k))
        }
        call.hush(to: told)
        return nil
    }

    /// What is there already isn't always seen, and who adds it once more misses it.
    private static func unseen(_ k: Clip, _ c: Comp, _ p: Project) -> String {
        if !k.enabled { return " It is switched off, so nobody sees it. To show it: \(Show.call("set", ["clip": .string(k.id), "set": ["enabled": true]]))." }
        return Spot.unseen(k, c, p).map { " " + $0 } ?? ""
    }

    /// Who writes what is there already may have meant that one.
    /// - Returns: The other one, when both are seen at the same time.
    @discardableResult private static func again(_ k: Clip, _ words: String, _ c: Comp, _ call: Call, except: Set<ID> = [], elsewhere: Bool = false) -> Clip? {
        func plain(_ s: String) -> String { Easing.key(s) }
        guard let o = c.clips.first(where: { $0.id != k.id && !except.contains($0.id) && $0.kind == .text && plain($0.prop("text").value.text) == plain(words) }), !plain(words).isEmpty else { return nil }
        let title = Titles.parts(o.id, c), name = title.isEmpty ? o.label : "the title \(Titles.ids(title)) “\(o.says)”"
        let from = title.map(\.start).min() ?? o.start, to = title.map(\.end).max() ?? o.end
        // At the same time it is there twice. (Which one goes is up to whoever asked: the older one may be somebody's work.)
        if min(to, k.end) - max(from, k.start) > min(to - from, k.duration) * 0.5 {
            let old = Show.call("delete_clips", ["clip": .string(o.id)])
            // (Who names another place may want both.)
            if elsewhere, (o.prop("position").value.point - k.prop("position").value.point).length > 1 { call.warn("\(Show.big(name)) says the same, at the same time (\(Show.span(from, to))), in another place. If only one was wanted: \(old) keeps the new one.") }
            else { call.warn("\(Show.big(name)) says the same, at the same time (\(Show.span(from, to))). Only one of them is needed: \(call.draft == nil ? "undo" : Show.call("delete_clips", ["clip": .string(k.id)])) keeps the old one, \(old) keeps the new one.") }
            return o
        }
        call.warn("\(Show.big(name)) says the same already, at \(Show.span(from, to)).\(call.otherwise("If that one was meant", "change it", made: [k.id])) \(changes(o))")
        return nil
    }

    /// How a text that is there gets what somebody wanted from a new one. One call for each wish: an example with “fadeOut” alone was copied by those
    /// who wanted the words to grow.
    private static func changes(_ k: Clip) -> String {
        let id = JSON.string(k.id)
        return "Other words: \(Show.call("set", ["clip": id, "set": ["text": "<the new words>"]])). Another time: \(Show.call("move", ["clip": id, "to": "<seconds>"])). Growing: \(Show.call("animate", ["clip": id, "property": "scale", "from": 100, "to": 120])). "
            + (Motion.leaves(k) ? "It fades out already at its end." : "Fading out: \(Show.call("set", ["clip": id, "set": ["fadeOut": 0.5]])).")
    }

    /// Text that is wider than the frame gets smaller or breaks into lines, so nobody has to calculate.
    static func fitText(_ id: ID, _ comp: ID, sized: Bool, _ call: Call, in p: inout Project) {
        guard let c = p.comp(comp), let k = c.clip(id), k.props["wrap"] == nil, k.props["reveal"]?.keys.isEmpty ?? true else { return }
        let room = (c.size.x * 0.88).rounded(), size = Sizing.shown(k, p, c)
        guard size.x > room else { return }
        let now = k.prop("size").value.number, share = room / size.x
        let words = k.prop("text").value.text.split(whereSeparator: { " \n".contains($0) })
        // A few words get smaller; sentences break.
        if !sized, share > 0.6 || words.count < 3 {
            let s = max(12, (now * share).rounded(.down))
            Edits.change(id, comp, in: &p) { $0.props["size"] = Prop(.number(s)) }
            call.warn("At size \(now.short) the text is wider than the frame, so it is set in size \(s.short). For lines of your own put \\n in the text.")
        } else {
            Edits.change(id, comp, in: &p) { $0.props["wrap"] = Prop(.number(room)) }
            call.warn("The text is wider than the frame, so it breaks into lines at \(Int(room)) pixels (“wrap”).")
            guard let k = p.comp(comp)?.clip(id) else { return }
            let longest = words.map { w -> Double in var t = k; t.props["wrap"] = nil; t.props["text"] = Prop(.text(String(w))); return Sizing.shown(t, p, c).x }.max() ?? 0
            if longest > room {
                let s = max(12, (now * room / longest).rounded(.down))
                Edits.change(id, comp, in: &p) { $0.props["size"] = Prop(.number(s)) }
                call.warn("One word alone is wider than the frame at size \(now.short), so the size is \(s.short).")
            }
        }
    }

    static func shape(_ call: Call) throws -> CommandResult {
        let words = ["circle": "ellipse", "oval": "ellipse", "rect": "rectangle", "square": "rectangle", "box": "rectangle", "triangle": "polygon", "hexagon": "polygon", "pentagon": "polygon", "speechbubble": "bubble", "donut": "ring", "starburst": "burst", "drawing": "path", "roundedrectangle": "rectangle"]
        // "shape": "confetti" is a picture that is drawn, and has its own command.
        if let s = call["shape"]?.text, words[Easing.key(s)] == nil, !ClipProps.shapes.contains(where: { [Easing.key($0.id), Easing.key($0.name)].contains(Easing.key(s)) }), let x = Words.place(s, except: "add_shape"), x.command == "add_generator",
           let d = call.handed(to: x.command, without: "shape", [x.arg: .string(x.said), "size": .null, "from": .null, "to": .null, "position": .null, "fill": .null, "stroke": .null, "strokeWidth": .null], "“\(x.name)” is \(x.what), so \(x.command) was used.") { throw d }
        let said = Easing.key(call["shape"]?.text ?? ""), kind = try call.choice("shape", ClipProps.shapes.map(\.id), also: words) ?? "rectangle"
        try spread(call)
        var more = call.takeRest()
        // A line has no inside: its color is the one of its outline.
        let bare = ["line", "arrow", "arc"].contains(kind)
        for a in ["size", "fill", "stroke", "strokeWidth", "position"] { if let v = call[a] { more.append((bare && a == "fill" && !call.has("stroke") ? "stroke" : a, v)) } }
        if let n = ["triangle": 3, "pentagon": 5, "hexagon": 6][said], !more.contains(where: { ["points", "sides"].contains(Easing.key($0.name)) }) { more.append(("points", .num(n))) }
        if said == "roundedrectangle", !more.contains(where: { ["round", "cornerradius", "radius"].contains(Easing.key($0.name)) }) { more.append(("round", 40)) }
        let isPlaced = ["position", "from", "to"].contains(where: call.has) || more.contains { ["x", "y", "position", "pos"].contains(Easing.key($0.name)) }
        let (id, comp, new, old): (ID, ID, Project, Clip?) = try call.edit { p in
            let f = try call.finder(p), was = p, told = call.warnings
            var k = Clip(id: p.newID("c"), kind: .shape, name: ClipProps.shapes.first { $0.id == kind }?.name ?? kind, duration: try length(call, f, usual: 4, start: try Spot.begin(.above, call, f)))
            k.props = ClipProps.newShape(kind, unit: f.comp.unit)
            if said == "square", let s = call["size"].flatMap(Read.numbers), s.count == 1 { more.removeAll { $0.name == "size" }; more.append(("size", .string("\(s[0].value), \(s[0].value)"))) }
            try stretch(&k, isPlaced: call.has("position") || more.contains { ["x", "y", "position", "pos"].contains(Easing.key($0.name)) }, call, f)
            k = try Spot.place(k, .above, call, f, in: &p)
            try finish([k.id], more, call, f.comp.id, in: &p)
            // The same once more over itself is no other picture.
            if let n = p.comp(f.comp.id)?.clip(k.id), case let l = try call.lane(f.comp), let o = f.comp.clips.first(where: { same($0, n) && (l == nil || l == $0.lane) }) { p = was; call.hush(to: told); return ((o.id, f.comp.id, p, o), "Add \(k.name.lowercased())") }
            Spot.room(since: f.comp, call, in: p)
            return ((k.id, f.comp.id, p, nil), "Add \(k.name.lowercased())")
        }
        if let o = old { return CommandResult("Nothing was added: \(o.label) is there already, at \(Show.span(o)), and looks like that.\(new.comp(comp).map { unseen(o, $0, new) } ?? "") For a second one say where, with “position”. Another place for this one: \(Show.call("set", ["clip": .string(o.id), "set": ["position": "<x, y>"]])).", data: ["clip": .string(o.id), "clips": .list([o.id])]) }
        // In the middle, where nobody said anything about a place, it lies over the words.
        if !isPlaced, let c = new.comp(comp), let k = c.clip(id), let t = c.clips.first(where: { Check.isText($0, c) && $0.lane < k.lane && min($0.end, k.end) - max($0.start, k.start) > 0.2 && Check.shared(k, $0, new, c) > 0.1 && !Check.isBehind($0, new, c, except: id) }), k.prop("fill").value.color.a > 0.5 {
            // (Mostly it was meant to be behind them.)
            let way = beside(k, new, c).map { " To put it elsewhere: \(Show.call("set", ["clip": .string(id), "set": ["position": .string("\(Int($0.x)), \(Int($0.y))")]]))." } ?? ""
            call.warn("It lies in front of \(t.label). To have the words in front of it: \(Show.call("move", ["clip": .string(t.id), "lane": "front"])).\(way)")
        }
        return report([id], call, comp, new)
    }

    /// The nearest place in the frame where a clip covers no words: above, below or beside all of them.
    private static func beside(_ k: Clip, _ p: Project, _ c: Comp) -> Vec2? {
        let words = c.clips.filter { $0.id != k.id && Check.isText($0, c) && min($0.end, k.end) - max($0.start, k.start) > 0.2 }.compactMap { Sizing.box($0, p, c, at: (max($0.start, k.start) + min($0.end, k.end)) / 2) }
        guard let first = words.first, let b = Sizing.box(k, p, c, at: k.start + k.duration / 2), k.prop("position").keys.isEmpty else { return nil }
        let all = words.dropFirst().reduce(first) { (Vec2(min($0.min.x, $1.min.x), min($0.min.y, $1.min.y)), Vec2(max($0.max.x, $1.max.x), max($0.max.y, $1.max.y))) }, gap = (c.size.y * 0.02).rounded(.up), w = c.size.x / 2, h = c.size.y / 2
        let ways = [Vec2(0, (all.min.y - gap - b.max.y).rounded(.down)), Vec2(0, (all.max.y + gap - b.min.y).rounded(.up)), Vec2((all.min.x - gap - b.max.x).rounded(.down), 0), Vec2((all.max.x + gap - b.min.x).rounded(.up), 0)]
        return ways.filter { b.min.x + $0.x >= -w && b.max.x + $0.x <= w && b.min.y + $0.y >= -h && b.max.y + $0.y <= h }.min { $0.length < $1.length }.map { k.prop("position").value.point + $0 }
    }

    /// Something that fills the frame above the main lane hides what plays there.
    private static func covers(_ k: Clip, _ name: String, _ c: Comp, both: Bool, _ call: Call) {
        guard k.lane > 0, !c.lane(k.lane).hidden, Timeline.lane(0, of: c).contains(where: { !Timeline.isGap($0) && $0.start < k.end - 1e-6 && $0.end > k.start + 1e-6 }) else { return }
        let way = both ? " To see both: \(Show.call("set", ["clip": .string(k.id), "set": ["blend": "screen", "opacity": 60]]))." : ""
        call.warn("\(name) fills the frame, so it hides the main lane from \(Show.time(k.start)) to \(Show.time(min(k.end, Edits.pictureEnd(c)))).\(way)\(call.otherwise("To show it between the clips instead", "\(call.op.name) with “after” and a clip of the main lane", made: [k.id]))")
    }

    /// Whether two clips are the same picture at the same time.
    private static func same(_ a: Clip, _ b: Clip, place: Bool = true) -> Bool {
        // (As they are saved: times are rounded then.)
        func plain(_ k: Clip) -> JSON { JSON.from(k.props.filter { $0.key != "position" }) }
        func at(_ k: Clip) -> JSON { JSON.from(k.prop("position")) }
        return a.id != b.id && a.kind == b.kind && abs(a.start - b.start) < 0.02 && abs(a.duration - b.duration) < 0.02 && plain(a) == plain(b) && (!place || at(a) == at(b))
            && a.effects.map(\.type) == b.effects.map(\.type) && a.effects.map(\.params) == b.effects.map(\.params) && a.effects.map(\.enabled) == b.effects.map(\.enabled) && a.blend == b.blend && a.masks.isEmpty == b.masks.isEmpty
    }

    static func solid(_ call: Call) throws -> CommandResult {
        try spread(call, apart: true)
        let more = call.takeRest() + (call["color"].map { [("color", $0)] } ?? [])
        let (id, comp, new, old): (ID, ID, Project, Clip?) = try call.edit { p in
            let was = p, told = call.warnings, f = try call.finder(p), k = Clip(id: p.newID("c"), kind: .solid, name: "Solid", duration: try length(call, f, usual: 3, start: try Spot.begin(.main, call, f), clip: false))
            let placed = try Spot.place(k, .main, hides: !more.contains { ["scale", "size", "position", "opacity", "blend"].contains(Easing.key($0.name)) }, call, f, in: &p)
            try finish([placed.id], more, call, f.comp.id, in: &p)
            if let n = p.comp(f.comp.id)?.clip(placed.id), case let l = try call.lane(f.comp), let o = f.comp.clips.first(where: { same($0, n) && (l == nil || l == $0.lane) }) { p = was; call.hush(to: told); return ((o.id, f.comp.id, p, o), "Add a solid") }
            Spot.room(since: f.comp, call, in: p)
            if let c = p.comp(f.comp.id), let n = c.clip(placed.id), Check.hides(n, at: n.start + n.duration / 2, p, c) { covers(n, "It", c, both: false, call) }
            return ((placed.id, f.comp.id, p, nil), "Add a solid")
        }
        if let o = old { return CommandResult("Nothing was added: \(o.label) is there already, at \(Show.span(o)), and looks like that.\(new.comp(comp).map { unseen(o, $0, new) } ?? "") For a second one say when, with “at”.", data: ["clip": .string(o.id), "clips": .list([o.id])]) }
        return report([id], call, comp, new)
    }

    static func adjustment(_ call: Call) throws -> CommandResult {
        try spread(call, apart: true)
        let more = call.takeRest().flatMap { Spoken.several($0.name, $0.value) ?? [$0] }
        let (id, comp, new, old): (ID, ID, Project, Clip?) = try call.edit { p in
            let was = p, told = call.warnings, f = try call.finder(p), c = Spot.home(call, f), start = try f.moment("at") ?? 0
            guard !c.clips.isEmpty else { throw CommandError("The timeline is empty, so there is nothing to adjust. Add clips first.") }
            let long = max(c.frame, c.duration - start)
            var k = Clip(id: p.newID("c"), kind: .adjustment, name: "Adjustment", lane: Edits.top(c), start: start, duration: try length(call, f, usual: long, start: start, clip: false))
            let lane = Spot.layer(try call.lane(c), [k], c, call), isNamed = call["lane"].map { Read.number($0) != nil } ?? false
            if let lane, isNamed { try Finder.open(lane, c, p, else: " Without “lane” a free one is taken.") }
            k.lane = lane ?? k.lane
            k = p.edit(c.id) { Timeline.place(k, .free, in: &$0) } ?? k
            // What is on the lane that was asked for, or above it, stays as it is.
            if let lane, k.lane != lane {
                Spot.slideUnder([k.id], from: lane, .on, call, c.id, in: &p)
                k = p.comp(c.id)?.clip(k.id) ?? k
                if isNamed, k.lane != lane { call.warn(Setter.missed(lane, k)) }
            }
            // Settings are for the effect that comes with it.
            let own = more.filter { k.spec($0.name) != nil || ["name", "blend", "opacity"].contains(Easing.key($0.name)) }, rest = more.filter { m in !own.contains { $0.name == m.name } }
            // A look is an effect that is known by its own name, also when it is asked for as one.
            var graded: String?
            func look(_ j: JSON, _ own: [String: JSON] = [:], preset: String? = nil) throws -> Effects.Wanted {
                let o = try Effects.over(j, own: own, preset: preset, call)
                graded = o.name
                return o.put
            }
            let list = try (call["look"].map { [try look($0)] } ?? []) + Effects.wanted(call).map { w in Words.known(w.name, [.filter, .audio]) == nil && Words.look(w.name) != nil ? try look(.string(w.name), w.settings, preset: w.preset) : w }, names = list.map(\.name)
            let fx = try list.enumerated().map { i, w in try Effects.add(w.name, i == 0 ? w.settings.merging(rest.map { ($0.name, $0.value) }) { a, _ in a } : w.settings, preset: w.preset, to: k.id, c.id, call, in: &p).text }
            call.got = fx.isEmpty ? [] : ["has \(Read.list(fx))"]
            if names.isEmpty { call.warn("An adjustment clip does nothing until it has an effect: add_effect or apply_look on \(k.id).") }
            if !own.isEmpty || (names.isEmpty && !rest.isEmpty) { try Setter(call: call, comp: c.id).apply(names.isEmpty ? more : own, to: [k.id], lenient: true, in: &p) }
            if !names.isEmpty { Edits.change(k.id, c.id, in: &p) { x in if x.name == "Adjustment", let e = x.effects.first { x.name = graded ?? EffectRegistry.shared[e.type]?.name ?? x.name } } }
            // The same once more on top of itself is twice as much of it.
            if let n = p.comp(c.id)?.clip(k.id), let o = c.clips.first(where: { same($0, n) && (lane == nil || lane == $0.lane) }) { p = was; call.hush(to: told); return ((o.id, c.id, p, o), "Add an adjustment clip") }
            return ((k.id, c.id, p, nil), "Add an adjustment clip")
        }
        if let o = old { return CommandResult("Nothing was added: \(o.label) is there already, at \(Show.span(o)), with the same effects.\(new.comp(comp).map { unseen(o, $0, new) } ?? "") For more of it change that one: \(Show.call("read_project", ["clip": .string(o.id)])) shows its settings.", data: ["clip": .string(o.id), "clips": .list([o.id])]) }
        Spot.tellUnseen([id], since: nil, call, comp, in: new)
        return report([id], call, comp, new, extra: ["effect": .str(new.comp(comp)?.clip(id)?.effects.last?.id)])
    }

    /// Generators that fill the whole frame; through the others the picture below shows. (A test draws them all.)
    public static let filling: Set<String> = ["aurora", "blobs", "bubblesY2K", "checkerboard", "clouds", "countdown", "dotGrid", "gradient", "gridLines", "lavaLamp", "meshGradient", "neonTunnel", "network", "ninetiesShapes", "paperTexture",
                                       "plasma", "poolWater", "sampleCity", "silk", "smokeBackdrop", "starfield", "stripes", "synthHorizon", "tvStatic"]

    /// The generator with these words in its name; before anything is there also one that has to do with them. “y2k” is an effect as well, but
    /// that needs a picture, and here one of its own was asked for.
    private static func named(_ said: String, first: Bool) -> ID? {
        let w = Set(Op.words(said)), all = EffectRegistry.shared.all.filter { $0.kind == .generator }
        // (A fade is a movement, whatever is tagged with it.)
        guard !w.isEmpty, w.isDisjoint(with: ["fade", "fades", "fading"]) else { return nil }
        if let d = all.filter({ w.isSubset(of: Op.words($0.name)) }).min(by: { $0.name.count < $1.name.count }) { return d.id }
        return first ? all.compactMap { d in d.tags.firstIndex { Easing.key($0) == Easing.key(said) }.map { (id: d.id, place: $0) } }.min { $0.place < $1.place }?.id : nil
    }

    /// "red to blue", "gradient from pink to navy", "blue gradient": a gradient, and its colors.
    private static func mixed(_ name: String) -> [JSON]? {
        let s = name.lowercased().replacingOccurrences(of: #"\b(a|an|the|linear|smooth|soft|color|colour|gradient|background|backdrop|of|from)\b"#, with: " ", options: .regularExpression).replacingOccurrences(of: #"\s+(and|into|&|-|–)\s+"#, with: " to ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if let l = Settings.blend(.string(s))?.colors { return l }
        // One color goes to a dark one of its kind.
        guard name.lowercased().contains("gradient"), let c = Read.color(.string(s)), c.a > 0.5 else { return nil }
        return [.string(s), .string(RGBA(c.r * 0.2, c.g * 0.2, c.b * 0.2, 1).hex)]
    }

    static func generator(_ call: Call) throws -> CommandResult {
        // (“Heavy rain” is rain, and a lot of it.)
        let part = Effects.parted(try call.text("generator") ?? "", try call.text("preset"), [.generator], call), asked = part.name, mix = Words.known(asked, [.generator]) == nil ? mixed(asked) : nil, name = try mix != nil ? "gradient" : Words.known(asked, [.generator]) == nil ? named(asked, first: call.finder(call.project()).comp.clips.isEmpty) ?? asked : asked
        if Words.known(name, [.generator]) == nil {
            if ["solid", "color", "solidcolor", "plaincolor", "plain", "colorsolid", "solidbackground"].contains(Easing.key(name)), let d = call.handed(to: "add_solid", without: "generator", [:], "A plain color is add_solid.") { throw d }
            // "black": a picture of that color. It went to the transition of that name, four and a half seconds of it between two clips.
            if let c = Read.color(.string(name)), Settings.isColor(.string(name)), Easing.key(name) != "clear", let d = call.handed(to: "add_solid", without: "generator", ["color": .string(name)], "“\(name)” is a plain color, so add_solid was used.\(c == RGBA(0, 0, 0, 1) ? call.otherwise("To fade the video to black instead", Show.call("add_transition", ["transition": "fade to black", "at": "end"])) : "")") { throw d }
            // An effect needs a picture: without a clip it lies over all of them.
            if !call.rest.keys.contains(where: { Finder.isClip($0) }), Words.place(name, except: "add_generator", onto: true)?.command == "add_effect" || Words.find(name, kinds: [.generator]) == nil, let e = Words.known(name, [.filter]),
               let d = call.handed(to: "add_adjustment", without: "generator", ["effect": .string(name)], "“\(e.name)” is an effect. It needs a picture, so it lies over the video as an adjustment clip.") { throw d }
        }
        let def = try call.detoured("generator") {
            do { return try Effects.def(name, [.generator], "generator") } catch let e as Elsewhere where e.place.command == "apply_look" && Easing.key(e.place.name) != Easing.key(name) {
                // (A look that has to do with the word would tint every clip, and there still was no background.)
                let like = EffectRegistry.shared.search(name, kinds: [.generator]).prefix(6).map(\.id)
                throw CommandError("There is no generator “\(name)”. For a background in colors of your own: \(Show.call("add_generator", ["generator": "gradient", "settings": ["color1": "orange", "color2": "purple"]])).\(like.isEmpty ? " All of them: \(Show.call("list_effects", ["kind": "generators"]))." : " These may fit: \(like.joined(separator: ", ")).")")
            }
        }
        try spread(call, apart: true)
        var settings = try call.settings(), own: [(name: String, value: JSON)] = []
        // (A color that has a number is one of them, and the others stay as the words say.)
        if let mix, !settings.keys.contains(where: { Easing.key($0).contains("color") && $0.last?.isNumber != true }) {
            for (i, c) in mix.prefix(3).enumerated() where !settings.keys.contains(where: { Easing.key($0) == "color\(i + 1)" }) { settings["color\(i + 1)"] = c }
            call.warn("“\(asked)” was read as the generator gradient in these colors.")
        }
        // Its own settings go first, then what any clip has ("scale"), then what a setting is called elsewhere.
        let plain = Clip(id: "", kind: .solid, name: "", duration: 1)
        for r in call.takeRest() {
            // (The clip under it is clear: a color can only be one of the picture.)
            let clips = Setter.flags.contains(Easing.key(r.name)) || !Settings.isColor(r.value) && Finder.slot(r.name, plain, note: { _ in }) != nil
            if Finder.pick(r.name, def.allParams) != nil || !clips && !Settings.read([r.name: r.value], def, note: { _ in }).isEmpty { settings[r.name] = r.value } else { own.append(r) }
        }
        let preset = part.preset
        let faint = Settings.read(settings, def, note: { _ in }).contains { $0.spec.id == "mix" && (Read.number($0.value).map { $0.value > 0 && $0.value < ($0.unit != "%" && $0.value <= 1 ? 1 : 100) } ?? false) }
        let clear = faint || settings.values.contains { ["clear", "none", "transparent"].contains(Easing.key($0.text ?? "")) } || own.contains { ["opacity", "blend", "scale", "size"].contains(Easing.key($0.name)) }
        // One that would hide the video follows it, unless it is told where to go.
        let follows = try filling.contains(def.id) && !clear && !call.has("lane") && (Spot.way(call).map { $0 != "connect" } ?? !call.has("at"))
        let (id, said, comp, new, old): (ID, String, ID, Project, Clip?) = try call.edit { p in
            let was = p, told = call.warnings, f = try call.finder(p), c = Spot.home(call, f), end = Edits.pictureEnd(c), empty = c.clips.isEmpty || end == 0, at = try f.moment("at")
            // "lane": 0 is filled in without a thought. What can be seen through belongs over the picture that is there at that time, not after the last one.
            // (A tunnel at 30 % was put in front of the sunset it was to shine through, and the video got twice as long.)
            if !empty, clear || !filling.contains(def.id), let at, at < end - c.frame, try call.lane(c) == 0, !["after", "before", "how"].contains(where: call.has) {
                call.forget("lane")
                call.warn("On the main lane it would play before or after the clips there, not together with them. \(def.name) can be seen through\(filling.contains(def.id) ? " like this" : ""), so it lies over them.")
            }
            // Over the video it lasts as long as the video, in the row with the others only a while.
            let row = try empty || follows || call.has("after") || call.has("before") || call.lane(c) == 0 || (at ?? 0) >= end - c.frame
            var k = Clip(id: p.newID("c"), kind: .solid, name: def.name, duration: try length(call, f, usual: row ? 5 : max(c.frame, end - (at ?? 0)), start: try Spot.begin(row ? .main : .above, call, f), clip: false))
            k.props["color"] = Prop(.color(.clear))
            k = try Spot.place(k, row ? .main : .above, hides: !clear && filling.contains(def.id), call, f, in: &p)
            if !empty, k.lane == 0, !filling.contains(def.id), !call.has("after"), !call.has("before") { call.warn("On the main lane it plays after the clips there, not together with them. To lay it over the whole video: \(Show.call("move", ["clip": .string(k.id), "lane": 1, "to": 0])).") }
            let made = try Effects.add(name, settings, preset: preset, kinds: [.generator], to: k.id, c.id, call, in: &p)
            try finish([k.id], own, call, c.id, in: &p)
            Spot.room(since: c, call, in: p)
            if !clear, filling.contains(def.id) { covers(k, def.name, c, both: true, call) }
            // The same once more over itself: thicker confetti, and nobody had asked for that. (Two of them in one batch are meant.)
            let old = call.draft.map { $0.before(p.id)?.comp(c.id)?.clips.map(\.id) ?? [] } ?? c.clips.map(\.id)
            if let n = p.comp(c.id)?.clip(k.id), case let l = try call.lane(c), let o = c.clips.first(where: { same($0, n) && (l == nil || l == $0.lane) && old.contains($0.id) }) { p = was; call.hush(to: told); return ((o.id, "", c.id, p, o), "Add \(def.name)") }
            return ((k.id, made.text, c.id, p, nil), "Add \(def.name)")
        }
        if let o = old { return CommandResult("Nothing was added: \(o.label) is there already, at \(Show.span(o)), and looks like that.\(new.comp(comp).map { unseen(o, $0, new) } ?? "") For a second one say when, with “at”, or give it other “settings”.", data: ["clip": .string(o.id), "clips": .list([o.id])]) }
        if call.draft == nil, let c = new.comp(comp), let k = c.clip(id), let e = k.effects.first, let o = c.clips.first(where: { $0.id != id && $0.kind == .solid && $0.effects.first?.type == e.type && $0.effects.first?.params == e.params && $0.lane == k.lane }) {
            call.warn("\(o.label) looks the same and was there before, at \(Show.span(o)); this one plays \(k.start < o.start ? "before" : "after") it. If one of them is enough: undo, and go on with \(o.id).")
        }
        var r = report([id], call, comp, new, extra: ["effect": .str(new.comp(comp)?.clip(id)?.effects.first?.id)])
        if let with = said.range(of: " with ") { r.message += " It has \(said[with.upperBound...])." }
        return r
    }

    // MARK: Titles

    /// "title" is the design here and what it says for many: a word that is no design is a line of text.
    @Sendable static func design(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        func key(_ n: String) -> String? { rest.keys.first { Easing.key($0) == n } }
        var named = ["design", "preset", "template", "style", "type"].compactMap(key).first
        // "style": {"color": "gold"} is no design.
        if let n = named, let o = rest[n].map(Call.unpacked)?.object {
            (rest[n], named) = (nil, nil)
            for (k, v) in o { if let a = Op.find("add_title")?.arg(k) { given[a.name] = given[a.name] ?? v } else { rest[k] = rest[k] ?? v } }
        }
        // "title": "Y2K DREAMS" beside the same words in “texts” says once more what it reads.
        if let t = given["title"]?.text, Words.title(t) == nil, let l = given["texts"], strings(l).contains(where: { Easing.key($0) == Easing.key(t) }) { given["title"] = nil }
        if named == nil, let t = given["title"]?.text, Words.title(t) != nil || (given["texts"] != nil && key("headline") == nil) { return }
        if named != nil, let t = given["title"] {
            func isName(_ j: JSON?) -> Bool { j?.text.map { w in PresetRegistry.shared.titles.contains { Easing.key($0.name) == Easing.key(w) } || ["lowerthird", "lowerthirds"].contains(Easing.key(w)) } ?? false }
            // A design with its words beside it is what is meant, whatever a “style” says as well. Words come before those in “texts”.
            let worded = given["texts"] != nil || ["headline", "heading", "header", "maintext", "name", "line1", "toptext"].contains { key($0) != nil }
            if worded ? t.text.flatMap(Words.title) != nil : isName(t) && !isName(named.flatMap { rest[$0] }) { return }
            if let l = given["texts"], let w = t.text, let all = Read.lines(l) ?? Call.unpacked(l).text?.split(whereSeparator: { $0 == "|" || $0.isNewline }).map({ $0.trimmingCharacters(in: .whitespaces) }) { (given["texts"], given["title"]) = (.list([w] + all), nil) }
        }
        if let t = given["title"] { (rest["headline"], given["title"]) = (rest["headline"] ?? t, nil) }
        if let n = named { (given["title"], rest[n]) = (rest[n], nil) }
        // "name": "lower third" is the design as well when nothing else is.
        if given["title"] == nil, let n = key("name"), let t = rest[n]?.text, Words.title(t) != nil { (given["title"], rest[n]) = (rest[n], nil) }
    }

    /// Every piece of text in a list of lines, however they are written.
    private static func strings(_ j: JSON) -> [String] {
        let v = Call.unpacked(j)
        if let l = v.array { return l.flatMap(strings) }
        if let o = v.object { return o.values.flatMap(strings) }
        return v.text.map { [$0] + $0.split(whereSeparator: \.isNewline).map(String.init) } ?? []
    }

    static func title(_ call: Call) throws -> CommandResult {
        let all = PresetRegistry.shared.titles
        // "title": "list_effects: titles" is what the description says where to look.
        if ["listtitles", "listtitle", "titles", "list", "listeffects", "listeffectstitles"].contains(Easing.key(call["title"]?.text ?? "")) { call.forget("title") }
        if ["listmotions", "listmotion", "motions", "list", "listeffects", "listeffectsmotions"].contains(Easing.key(call["motion"]?.text ?? "")) { call.forget("motion") }
        let name = try call.text("title") ?? "Clean Title"
        guard let t = Words.title(name) ?? like(name, all, call) else {
            if let d = call.detour("title", name) { throw d }
            // (A mere likeness to something else would only lead away from titles.)
            if let o = Words.place(name, except: "add_title"), o.sure { throw CommandError("There is no title “\(name)”. \(o.hint)") }
            // {"title": "Ada Lovelace", "text": "Mathematician"}: a name and what stands under it, or a design that isn't there. Only who sent it knows.
            let under = call["texts"].flatMap { j in Read.lines(j) ?? Call.unpacked(j).text.map { [$0] } } ?? []
            let read = under.count == 1 && under[0].count < 200 ? " If these words are to be read, above “\(under[0])”: \(call.again(["title": nil, "texts": .list([name] + under)]))." : ""
            throw CommandError(all.isEmpty ? "There are no title designs in this version. Use add_text with a motion instead." : "There is no title “\(name)”.\(Words.meant(name, all.map(\.name)))\(read) Titles: \(all.map(\.name).joined(separator: ", ")).")
        }
        try spread(call)
        let own = Set(t.fields.map { Easing.key($0.name) }), given = call.takeRest { Titles.isCommon($0) && !own.contains(Easing.key($0)) } + ["position", "scale"].compactMap { n in call[n].map { (n, $0) } }
        var more = call.takeRest { isMotion($0) && !own.contains(Easing.key($0)) }
        let texts = try lines(call["texts"], t, call, &more), ways = Motion.named(try call.names("motion") + more.filter { isMotion($0.name) }.flatMap { Call.unpacked($0.value).strings ?? [] }), place = given + more.filter { m in Titles.isCommon(m.name) && !given.contains { $0.name == m.name } }
        guard texts.allSatisfy({ $0.utf8.count <= 5000 }) else { throw CommandError("That is too much text for a title: at most 5000 letters. add_text takes more.") }
        let color = try (call["color"] ?? more.first { Easing.key($0.name) == "color" }?.value).map { j -> RGBA in
            guard let c = Read.color(j) else { throw CommandError("“color” is a color like gold or #FFCC00, not \(Read.quoted(j)).") }
            return c
        }
        var moves: [String] = [], twin: [Clip] = []
        let (ids, comp, new): ([ID], ID, Project) = try call.edit { p in
            let was = p, told = call.warnings, f = try call.finder(p), start = f.comp.snapToFrame(try f.moment("at") ?? 0), long = try length(call, f, usual: t.id == "progressBar" ? max(t.duration, f.comp.duration - start) : t.duration, start: start)
            let ids = try build(t, texts, start: start, duration: max(f.comp.frame, f.comp.snapToFrame(long)), color: color, lane: call.lane(f.comp), f.comp.id, in: &p)
            if let l = try call.lane(f.comp), let c = p.comp(f.comp.id), case let made = ids.compactMap({ c.clip($0) }), let low = made.map(\.lane).min(), low != l {
                call.warn(l < 1 ? "A title goes above the main lane, so it is \(Titles.lanes(made))." : "Lane \(l) has no room for it there, so it is \(Titles.lanes(made)).")
            }
            // First its size, because where it fits depends on that.
            let set = Setter(call: call, comp: f.comp.id), small = p
            try set.apply(place.filter { $0.name == "scale" }, to: ids, in: &p)
            if let c = small.comp(f.comp.id), case let parts = ids.compactMap({ c.clip($0) }), let b = Titles.box(parts, small, c) {
                let most = Titles.room(b, c), now = p.comp(c.id)
                let grown = parts.map { k in (now?.clip(k.id)?.prop("scale").value.point.x ?? 0) / max(1e-6, k.prop("scale").value.point.x) }.max() ?? 1
                if most >= 1, grown > most {
                    p = small
                    Titles.grow(parts, most, from: b, c, in: &p)
                    call.warn("With this “scale” the title would stick out of the frame, so it is as large as fits.")
                }
            }
            try set.apply(place.filter { $0.name != "scale" }, to: ids, in: &p)
            let isPlaced = call.has("position") || place.contains { Titles.isPlace($0.name) }
            if !place.contains(where: { Titles.isPlace($0.name) }) { Titles.dodge(ids, f.comp.id, call, in: &p) }
            // A movement as add_text has it takes the place of the design's own. (One that isn't known costs nobody the title.)
            moves = []
            var odd: [String] = []
            for w in ways {
                guard let c = p.comp(f.comp.id) else { break }
                do {
                    let done = try Motion.give([w], ids.compactMap(c.clip), c, call, in: &p) { list, k, p in try list.map { Motion.does(try Motion.apply($0, to: k.id, c.id, duration: call.pace[Easing.key($0)], new: ids, call, in: &p)) } }.done
                    if let d = done.first { moves += d.changes } else { odd.append("“\(w)” is nothing for this title, so it was left out.") }
                } catch {
                    // (An effect is for its words, as with “title” in add_effect.)
                    let words = ids.filter { c.clip($0)?.kind == .text }
                    odd.append(offer(error, words.isEmpty ? ids : words))
                }
            }
            // The same design with the same words at the same time: a call that was sent again. (Where it is says nothing: a second one makes room for the first.)
            func row(_ l: [Clip]) -> [Clip] { l.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) } }
            if let c = p.comp(f.comp.id), let first = ids.first, case let parts = Titles.parts(first, c), case let made = row(parts.isEmpty ? ids.compactMap(c.clip) : parts), let l = try? call.lane(f.comp) ?? made.first?.lane,
               let o = (Titles.all(f.comp) + f.comp.clips.filter { $0.link == nil && $0.kind == .text }.map { [$0] }).map(row).first(where: { o in o.count == made.count && (!call.has("lane") || o.first?.lane == l) && zip(o, made).allSatisfy { same($0, $1, place: isPlaced) } }) {
                (twin, p) = (o, was)
                call.hush(to: told + odd)
                return ((o.map(\.id), f.comp.id, p), "Add title “\(t.name)”")
            }
            odd.forEach(call.warn)
            return ((ids, f.comp.id, p), "Add title “\(texts.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? t.name)”")
        }
        if !twin.isEmpty {
            let from = twin.map(\.start).min() ?? 0, to = twin.map(\.end).max() ?? 0
            return CommandResult("Nothing was added: the title \(Titles.ids(twin)) “\(Titles.main(twin)?.says ?? t.name)” is there already, at \(Show.span(from, to)), in the design \(t.name).\(new.comp(comp).map { c in twin.lazy.map { unseen($0, c, new) }.first { !$0.isEmpty } ?? "" } ?? "") For a second one say when, with “at”.", data: ["clip": .string(Titles.main(twin)?.id ?? twin[0].id), "clips": .list(twin.map(\.id))])
        }
        if let c = new.comp(comp) {
            let s = texts.first { !$0.isEmpty } ?? "", first = ids.compactMap { c.clip($0) }.first { $0.kind == .text && $0.prop("text").value.text == s }
            let other = first.flatMap { again($0, s, c, call, except: Set(ids), elsewhere: call.has("position") || place.contains { Titles.isPlace($0.name) }) }, own = Set(ids).union(other.map { o in [o.id] + Titles.parts(o.id, c).map(\.id) } ?? [])
            for k in ids.compactMap({ c.clip($0) }) where k.kind == .text { Check.overlaps(k, new, c, except: own).forEach(call.warn) }
        }
        if let c = new.comp(comp) { Titles.tellCount(ids.compactMap { c.clip($0) }, from: texts.first.flatMap(Titles.countFrom), call) }
        if !call.has("title"), !call.usual.contains("title") { call.warn("No design was named, so it is \(t.name). The others: \(Show.call("list_effects", ["kind": "titles"])).") }
        var r = report(ids, call, comp, new, title: t.name)
        if !moves.isEmpty { r.message += " It \(Read.list(moves))." }
        return r
    }

    /// "big_chrome": the only design that has one of the words in its name. How large it is or of which kind says nothing.
    private static func like(_ name: String, _ all: [TitlePreset], _ call: Call) -> TitlePreset? {
        let usual: Set<String> = ["title", "titles", "text", "style", "design", "large", "small", "huge", "simple", "animated", "modern", "cool", "nice", "bold", "main", "intro", "opening", "card", "name", "word", "words", "line", "lower", "third", "with", "slide", "fade", "clean", "default"]
        let w = Op.words(name).filter { $0.count > 3 && !usual.contains($0) }, fits = all.filter { t in Op.words(t.name).contains(where: w.contains) }
        guard fits.count == 1 else { return nil }
        call.warn("There is no title “\(name)”, so “\(fits[0].name)” was taken. All of them: \(Show.call("list_effects", ["kind": "titles"])).")
        return fits[0]
    }

    private static func isMotion(_ name: String) -> Bool { ["motion", "motions", "animation", "animations", "anim"].contains(Easing.key(name)) }

    /// A list of texts that each say when they show: {"texts": [{"text": "Milk", "at": 1}, {"text": "Eggs", "at": 3}]} is a command for each of them.
    static func several(_ name: String, _ u: JSON, _ given: [String: JSON], _ rest: [String: JSON]) -> Detour? {
        let when: Set<String> = ["at", "start", "time", "starttime", "begin", "from", "after"]
        guard let l = u.array, l.count > 1, l.allSatisfy({ o in o.object.map { o in o.keys.contains { when.contains(Easing.key($0)) } && o.keys.contains { Read.wording.contains(Easing.key($0)) } } ?? false }) else { return nil }
        var shared = given.merging(rest) { a, _ in a }
        for n in ["text", "texts"] { shared[n] = nil }
        let steps = l.map { j in JSON.object(shared.merging(j.object ?? [:]) { $1 }.merging(["op": .string(name)]) { $1 }) }
        return Detour(op: Op.batch, args: ["ops": .array(steps)], note: "They have times of their own, so each got its own \(name).")
    }

    /// Names for the first and the second line, whatever they are called in a design.
    static let first: Set<String> = ["headline", "heading", "header", "maintext", "main", "name", "line1", "toptext"]
    static let second: Set<String> = ["subtitle", "subtext", "sub", "subheading", "subheadline", "tagline", "role", "jobtitle", "description", "line2", "secondary", "secondarytext", "bottomtext", "secondline"]
    /// Everything that a line of a title is called, except for what a clip has itself.
    static let lineNames = Set(PresetRegistry.shared.titles.flatMap { $0.fields.map { Easing.key($0.name) } }).union(second).subtracting(["start", "place"])

    /// A countdown counts by itself. Of "3, 2, 1, Go!", in one text or in four, it takes the number it begins with and what comes after the last one.
    private static func count(_ j: JSON?, _ call: Call) -> JSON? {
        guard var all = j.flatMap({ j in Read.lines(j) ?? j.text.map { [Read.plain($0)] } }), all.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return j }
        func isBetween(_ c: Character) -> Bool { c.isWhitespace || ",.;:…-–—/|>→".contains(c) }
        let said = all.joined(separator: "\n")
        var rest = Substring(said), n: [Int] = []
        while case let t = rest.drop(while: isBetween), case let d = t.prefix(while: \.isNumber), let x = Int(d), n.last.map({ x == $0 - 1 }) ?? true { n.append(x); rest = t.dropFirst(d.count) }
        if n.count > 1 {
            let run = said.dropLast(rest.count).replacingOccurrences(of: "\n", with: ", "), word = String(rest.drop(while: isBetween))
            call.warn("This design counts by itself, so “\(run)” was read as a count from \(n[0]).")
            return .list([String(n[0])] + (word.isEmpty ? [] : [word]))
        }
        if all.count == 1 { all = all[0].split { $0 == "\n" || $0 == "|" }.map { $0.trimmingCharacters(in: .whitespaces) } }
        let i = all.firstIndex { $0.contains(where: \.isNumber) }
        if i == 0, Int(all[0]) != nil { return j }
        let number = i.map { all.remove(at: $0) } ?? "3", word = all.joined(separator: "\n"), first = String(Titles.countFrom(number) ?? 3)
        if i != 0 { call.warn("It counts from \(first)\(i == nil ? ", because no number was named," : "") and shows “\(word.replacingOccurrences(of: "\n", with: " / "))” at the end.") }
        if number != first { call.warn("A countdown shows only numbers, so “\(number)” was read as a count from \(first).\(number.contains(where: \.isLetter) ? " For other words use add_text." : "")") }
        return .list([first] + (word.isEmpty ? [] : [word]))
    }

    /// The texts of a title, by the order or the names of its fields.
    /// `more` gets what else is said there, like {"text": "HELLO", "position": "top"}.
    private static func lines(_ j: JSON?, _ t: TitlePreset, _ call: Call, _ more: inout [(name: String, value: JSON)]) throws -> [String] {
        let j = t.id == "countdownNumber" ? count(j, call) : j
        var out = t.fields.map { _ in "" }
        /// What is too much goes on in the last field, as it does with the lines of one text.
        func further(_ s: String) { if !out.isEmpty { out[out.count - 1] += (out[out.count - 1].isEmpty ? "" : "\n") + s } }
        func field(_ k: String) -> Int? { (t.fields.firstIndex { Easing.key($0.name) == Easing.key(k) } ?? Int(k).map { $0 - 1 }).flatMap { out.indices.contains($0) ? $0 : nil } }
        /// {"Name": "Ada"}, but also {"Text": "Ada", "Field": "Name"}: what is the name of a field says where, the rest what.
        func put(_ o: [String: JSON], _ i: Int?) {
            func add(_ s: String, _ i: Int) { out[i] += (out[i].isEmpty ? "" : " ") + s }
            let named = o.filter { field($0.key) != nil && $0.value.text != nil }
            if !named.isEmpty { for (k, v) in named { if let i = field(k) { add(v.text ?? "", i) } } } else {
                let said = o.sorted { $0.key < $1.key }.compactMap { k, v in v.text.map { (key: k, text: $0) } }, place = said.first { Int($0.text) == nil && field($0.text) != nil }
                let words = ["text", "content", "value", "string", "words", "caption", "label", "title", "headline"].compactMap { w in said.first { Easing.key($0.key) == w && $0.key != place?.key } }.first
                guard let s = words ?? said.first(where: { first.contains(Easing.key($0.key)) && $0.key != place?.key }) ?? said.first(where: { $0.key != place?.key }) else { return }
                if let i = place.flatMap({ field($0.text) }) ?? i ?? out.firstIndex(of: ""), out.indices.contains(i) { add(s.text, i) } else { further(s.text) }
                for (k, v) in o.sorted(by: { $0.key < $1.key }) where k != s.key && k != place?.key {
                    // {"main": "Ada Lovelace", "sub": "Mathematician"}
                    if second.contains(Easing.key(k)), out.count > 1, out[1].isEmpty, let v = v.text { out[1] = v; continue }
                    if Titles.isCommon(k) || isMotion(k) || Easing.key(k) == "color" { if !more.contains(where: { $0.name == k }) { more.append((k, v)) } } else if !["index", "order", "line", "id", "type", "field"].contains(Easing.key(k)) { call.warn("“\(k)” of a text is up to the design “\(t.name)”, so it was ignored.") }
                }
            }
            for k in o.keys.sorted() where !named.isEmpty && named[k] == nil { call.warn("“\(t.name)” has no field “\(k)”. Its fields: \(t.fields.map(\.name).joined(separator: ", ")).") }
        }
        // (Some send each line as an object that was written as text.)
        /// {"text": "Milk"}, {"text": "Eggs"} are lines in their order. Different names say where each goes: {"label": …}, {"value": …}.
        func plain(_ a: [JSON]) -> [JSON] {
            let keys = Set(a.flatMap { ($0.object ?? [:]).keys.map(Easing.key) })
            return a.count > 1 && (keys.count == 1 || !keys.contains { field($0) != nil }) ? Read.lines(.array(a))?.map(JSON.string) ?? a : a
        }
        if let o = j?.object { put(o, nil) } else if let a = j?.array.map({ plain($0.map { x in Call.unpacked(x).object.map(JSON.object) ?? x }) }) {
            if a.count > out.count, a.allSatisfy({ o in o.object.map { !$0.keys.contains { field($0) != nil } } ?? true }) { call.onceDone("“\(t.name)” has \(Read.count(out.count, "field")) (\(t.fields.map(\.name).joined(separator: ", "))); the texts after that are further lines of \(out.count == 1 ? "it" : "the last one").\(call.otherwise("For lines of one size", Show.call("add_text", .object(["at", "duration", "end", "after", "before", "position", "color"].reduce(into: ["text": .string(String(a.compactMap { $0.text ?? $0.object?.values.first?.text }.joined(separator: "\n").prefix(300)))]) { o, n in o[n] = call[n] }))))") }
            for (i, v) in a.enumerated() { if let o = v.object { put(o, i) } else if i < out.count { out[i] = v.text ?? "" } else if let s = v.text { further(s) } }
        } else if let s = j?.text.map(Read.plain) {
            // Lines, "Ada Lovelace | Mathematician", or "Ada Lovelace, Mathematician" where a name and a role are asked for.
            let role = t.fields.count == 2 && t.fields[0].name == "Name", mark: Character = s.contains("\n") || out.count < 2 ? "\n" : s.contains("|") ? "|" : role && s.contains(",") ? "," : "\n"
            let parts = s.split(separator: mark, maxSplits: max(0, out.count - 1), omittingEmptySubsequences: false).map { mark == "\n" ? String($0) : $0.trimmingCharacters(in: .whitespaces) }
            for (i, v) in parts.enumerated() where i < out.count { out[i] = v }
        }
        // Named directly: "Name": "Ada".
        var odd: [String] = [], others: [(name: String, value: JSON)] = []
        for r in call.takeRest().sorted(by: { first.contains(Easing.key($0.name)) && !first.contains(Easing.key($1.name)) }) {
            let k = Easing.key(r.name)
            // "headline" and "subtitle" go to the first and the second line, whatever they are called in this design.
            if !t.fields.contains(where: { Easing.key($0.name) == k }), let i = first.contains(k) ? 0 : second.contains(k) ? 1 : nil, out.indices.contains(i), out[i].isEmpty, let s = r.value.text { out[i] = s; continue }
            if let i = t.fields.firstIndex(where: { Easing.key($0.name) == Easing.key(r.name) }) { out[i] = r.value.text ?? "" } else if ["design", "preset", "template", "style", "type"].contains(k), call.has("title") { others.append(r) } else if first.contains(k), let s = r.value.text { call.warn("Every field of “\(t.name)” has its words already, so “\(s)” was left out.") } else { odd.append("“\(r.name)”") }
        }
        if !others.isEmpty {
            let d = others.lazy.compactMap { o in PresetRegistry.shared.titles.first { Easing.key($0.name) == Easing.key(o.value.text ?? "") && $0.id != t.id } }.first
            call.warn("\(Read.list(others.map { "“\($0.name)”" })) \(others.count == 1 ? "means" : "mean") the same as “title”, which was given too, so \(others.count == 1 ? "it was" : "they were") ignored.\(d.map { call.otherwise("If the design \($0.name) was meant", Show.call("add_title", ["title": .string($0.name), "texts": .list(out.filter { !$0.isEmpty }), "at": call["at"] ?? .null])) } ?? "")")
        }
        if !odd.isEmpty { call.warn("add_title doesn't take \(Read.list(odd, "or")), so \(odd.count == 1 ? "it was" : "they were") ignored. The fields of “\(t.name)”: \(t.fields.map(\.name).joined(separator: ", ")).") }
        try Missing.words(out)
        // Some say something sensible without being told: 3, 2, 1, Go! A bar needs no words.
        if out.allSatisfy(\.isEmpty), let own = ["countdownNumber": t.fields.map(\.example), "followButton": t.fields.map(\.example), "progressBar": [" "]][t.id] { return own }
        if out.allSatisfy(\.isEmpty) { throw CommandError("What should it say? “\(t.name)” has the \(t.fields.count == 1 ? "field" : "fields") \(Read.list(t.fields.map(\.name))). Put your own words in this order: \(Show.call("add_title", ["project": call.found.map { .string($0) } ?? .null, "title": .string(t.name), "texts": .list(t.fields.map { "<\($0.name)>" }), "at": call["at"] ?? .null])).") }
        return out.map(Read.plain)
    }

    /// Places the clips of a title on free lanes above, all shifted together, with ids of their own.
    static func build(_ t: TitlePreset, _ texts: [String], start: Double, duration: Double, color: RGBA?, lane: Int?, _ comp: ID, in p: inout Project) throws -> [ID] {
        guard let c = p.comp(comp) else { return [] }
        var made = t.build(texts, TitlePreset.Context(comp: c, start: start, duration: duration, color: color))
        // Many designs are white and have no color of their own: there it is for the words.
        if let color, !made.contains(where: { $0.props.values.contains { $0.value == .color(color) } }) { for i in made.indices where made[i].kind == .text { made[i].props["color"] = Prop(.color(color)) } }
        guard !made.isEmpty else { throw CommandError("“\(t.name)” made nothing out of these texts.") }
        var ids: [ID: ID] = [:]
        for k in made { ids[k.id] = p.newID("c") }
        var up = max(1, lane ?? Edits.front(start, start + duration, p, c)) - 1
        while made.contains(where: { !Timeline.isFree($0.lane + up, $0.start, $0.end, in: c) || c.lane($0.lane + up).locked || c.lane($0.lane + up).hidden }) { up += 1 }
        for m in made {
            var k = Edits.fresh(m, id: ids[m.id] ?? p.newID("c"), in: &p)
            k.lane += up
            k.start = max(0, c.snapToFrame(k.start))
            k.duration = max(c.frame, c.snapToFrame(k.duration))
            k.parent = k.parent.flatMap { ids[$0] }
            k.matte = k.matte.flatMap { x in ids[x.clip].map { Matte(clip: $0, kind: x.kind, inverted: x.inverted) } }
            // They stay together when one of them is moved.
            if made.count > 1 { k.link = ids[made[0].id] }
            p.edit(comp) { $0.clips.append(k) }
        }
        return made.compactMap { ids[$0.id] }
    }
}
