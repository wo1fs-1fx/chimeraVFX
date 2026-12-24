import EditCore
import EditEffects
import EditRender
import Foundation

extension Arg {
    static let clips = Arg.need("clip", .clips, "Ids or names with commas, or \"all\", \"lane 1\", \"texts\", \"selected\"", aliases: ["clips", "id", "ids", "target", "targets", "clip_id", "clip_ids"])
    static let clip = Arg.need("clip", .clip, "Clip id or name", aliases: ["id", "target", "clip_id"])
}

extension Op {
    static let editOps: [Op] = [
        // (What people ask for goes first: “half as loud” and “half speed” went to tools with such words in their names.)
        Op("set", .clips, .changes, "Changes clips. How loud: volume 50 is half as loud. How fast: speed 0.5 is half speed, slow motion. What a text says: text. And position, scale, rotation, opacity, crop, blend, fit, start, duration, lane, muted, enabled, all text and shape properties", [
            .clips,
            // (The values in it change nothing: small models send an example as it is, and had two videos blended and see-through that way.)
            Arg("set", .object, "What to change, like {\"speed\": 1, \"volume\": 100, \"opacity\": 100}. \"+=10\" adds. Effect settings: \"glow.amount\"", aliases: ["props", "properties", "values", "changes", "settings", "property_values"]),
            Arg("at", .time, "Sets keyframes at this second of the clip instead of one value for all of it", aliases: ["keyframe_at", "at_time"]), .comp,
        ], aliases: ["set_property", "set_properties", "update_clip", "edit_clip", "modify_clip", "change_clip", "set_clip"], order: ["clip"], example: ["clip": "c3", "set": ["scale": 120, "opacity": 80]], reading: { given, rest in
            // [{"property": "scale", "value": 120}]
            if let j = given["set"], Call.unpacked(j).object == nil, let o = Spoken.pairs(j) { given["set"] = o }
            // {"property": "scale", "value": 120}, {"property": "scale", "from": 80, "to": 120}
            func take(_ names: Set<String>) -> JSON? { rest.keys.first { names.contains(Easing.key($0)) }.flatMap { rest.removeValue(forKey: $0) } }
            let names: Set = ["property", "propertyname", "prop", "attribute", "attributename", "key", "param", "parameter", "field"], values: Set = ["value", "propertyvalue", "attributevalue", "newvalue", "to"]
            if let k = rest.keys.first(where: { names.contains(Easing.key($0)) }), let name = rest[k]?.text, rest.keys.contains(where: { values.contains(Easing.key($0)) || Easing.key($0) == "from" }) {
                let from = take(["from"]), to = take(values)
                (rest[k], rest[name]) = (nil, from.map { .object(["from": $0, "to": to ?? .null]) } ?? to)
            }
            if let d = Editing.others(given, rest) { throw d }
        }, run: Editing.set),
        Op("get_clip", .clips, .reads, "Everything about a clip: times, source, all properties with units, keyframes, effects with their settings", [.clips, .comp],
           aliases: ["inspect_clip", "clip_info", "read_clip", "describe_clip", "show_clip"], order: ["clip"], example: ["clip": "c3"], run: Editing.get),
        Op("split", .clips, .changes, "Cuts clips in two at one or more times. The left part keeps its id", [
            .need("at", .value, "Time on the timeline, several like \"2, 4.5\", or \"beats\", \"bars\", \"markers\", \"scenes\" (every shot of the video)", aliases: ["time", "times", "t", "position", "where"]),
            Arg("clip", .clips, "Which clips; the one on the main lane at that time without it", aliases: ["clips", "id", "ids", "target", "clip_id"]), .comp,
        ], aliases: ["split_clip", "cut", "cut_clip", "blade", "razor"], order: ["at", "clip"], example: ["clip": "c1", "at": 4.5], reading: { given, rest in
            // "clip": "c2 at 3"
            if given["at"] == nil, let s = given["clip"]?.text, let r = s.range(of: #"\s+at\s+[\d:.]+\s*(s|sec|seconds?)?$"#, options: [.regularExpression, .caseInsensitive]) {
                (given["clip"], given["at"]) = (.string(String(s[..<r.lowerBound])), .string(s[r].filter { $0.isNumber || ":.".contains($0) }))
            }
            // "parts": 3 are two cuts, at a third and at two thirds.
            if given["at"] == nil, let k = rest.keys.first(where: { ["parts", "pieces", "segments", "count", "into", "numparts", "numberofparts"].contains(Easing.key($0)) }), let n = rest[k].flatMap({ Read.number($0)?.value }), n >= 2, n <= 100 {
                rest[k] = nil
                given["at"] = .array((1..<Int(n)).map { i -> JSON in .string("\(100 * Double(i) / Double(Int(n)))%") })
            }
            // "start": 2, "end": 3.5, and "at": 2, "end": 3.5
            let ends = given["at"].map { at in rest.merging(["from": at]) { a, _ in a } } ?? rest
            if let s = Stretch(ends), given["at"] == nil || s.from != nil && s.to != nil, !s.isBackwards {
                for n in s.names { rest[n] = nil }
                given["at"] = .object(ends.filter { s.names.contains($0.key) })
            }
        }, run: Editing.split),
        Op("trim", .clips, .changes, "Makes a clip shorter or longer: what is between its new start and end stays. A piece out of the middle: delete_range", [
            Arg("clip", .clips, "Ids or names. Without it “end” is about the whole video", aliases: Arg.clips.aliases), Arg("start", .time, "New start, as a time on the timeline", aliases: ["from", "new_start"]), Arg("end", .time, "New end, as a time on the timeline; \"end-5\" is five seconds before the end", aliases: ["to", "new_end", "until"]),
            Arg("duration", .time, "New length in seconds; the start stays", aliases: ["length", "durations", "lengths"]), Arg("in", .time, "New first second of the file", aliases: ["source_in", "source_start", "in_point"]), Arg("out", .time, "New last second of the file", aliases: ["source_out", "source_end", "out_point"]),
            Arg("ripple", .flag, "Also lets later clips on other lanes follow"), .comp,
        ], aliases: ["trim_clip", "shorten", "extend"], order: ["clip"], example: ["clip": "c2", "duration": 3], reading: { given, rest in
            // "start_offset": 1, "from_end": 0.5: how much goes at a side.
            let sides: [(arg: String, sign: String, words: Set<String>)] = [
                ("start", "+", ["startoffset", "fromstart", "left", "starttrim", "trimfromstart", "cutstart", "cutfromstart", "head", "removestart", "offsetstart"]),
                ("end", "-", ["endoffset", "fromend", "right", "endtrim", "trimfromend", "cutend", "cutfromend", "tail", "removeend", "offsetend"]),
            ]
            let side = rest.keys.first { ["side", "edge"].contains(Easing.key($0)) }, much = rest.keys.first { ["amount", "by", "seconds", "delta"].contains(Easing.key($0)) }
            if let a = side, let b = much, let w = rest[a]?.text.map(Easing.key), let one = sides.first(where: { $0.arg == w || $0.words.contains(w) || ["start": ["in", "front", "beginning"], "end": ["out", "back"]][$0.arg]?.contains(w) == true }) {
                (rest[one.words.first ?? ""], rest[a], rest[b]) = (rest[b], nil, nil)
            }
            for s in sides where given[s.arg] == nil {
                if let k = rest.keys.first(where: { s.words.contains(Easing.key($0)) }), let v = rest[k], let n = Read.number(v), n.value > 0 { (given[s.arg], rest[k]) = (.string("\(s.sign)\(v.text ?? "")"), nil) }
            }
            // Without a clip the whole video is meant: up to there, or a part of it.
            // "clip": "all" with one end for all of them is the same.
            let whole = given["clip"].flatMap(\.text).map { ["all", "everything", "allclips", "video", "wholevideo", "thevideo", "timeline", "project"].contains(Easing.key($0)) } ?? false && ["start", "in", "duration"].allSatisfy { given[$0] == nil } && given["end"]?.text.map { !$0.hasPrefix("-") && !$0.hasPrefix("+") } ?? false
            guard given["clip"] == nil || whole, let end = given["end"] ?? given["out"], let cut = Op.find("delete_range") else { return }
            func second(_ j: JSON) -> Double? { TimeText.read(j, rate: FrameRate(30), length: 0) }
            let last: JSON = end.text.map { $0.hasPrefix("-") ? .string("end\($0)") : end } ?? end
            // "duration": 2, "end": 86 is from 84 to 86.
            let from = given["duration"].flatMap(second).flatMap { d in second(end).flatMap { $0 > d ? JSON.number(($0 - d).tidy) : nil } }
            // ("except": "song" is what isn't cut.)
            let stay = given["except"] ?? rest["keep"] ?? .null
            let group = given["comp"]?.text.map { "“\($0)”" }
            // (Both ends are told by `Editing.part`, which knows how long the video is.)
            guard let a = given["start"] ?? given["in"] ?? from, second(a) != 0 else { throw Detour(op: cut, args: rest.merging(["from": last, "to": "end", "keep": stay, "comp": given["comp"] ?? .null]) { $1 }, note: whole ? "All clips can't end at the same time, so this was read as the end of \(group ?? "the video")." : "No “clip” was named, so this is about \(group.map { "all of \($0)" } ?? "the whole video").") }
        }, run: Editing.trim),
        Op("move", .clips, .changes, "Moves clips to another time, place in the row or lane", [
            .clips, Arg("to", .time, "New start on the timeline", aliases: ["at", "start", "time", "position", "start_time"]), Arg("by", .text, "Seconds later; negative is earlier", aliases: ["offset", "delta", "shift"]),
            .after, .before, .lane, .comp,
        ], aliases: ["move_clip", "reorder_clips", "reorder", "shift_clip"], order: ["clip", "to"], example: ["clip": "c3", "after": "c1"], reading: { given, rest in
            // "clip": "c2 to 5", "c3 before c2"
            if ["to", "by", "after", "before"].allSatisfy({ given[$0] == nil }), let s = given["clip"]?.text, let r = s.range(of: #"\s+(to\s+[\d:.]+\s*(s|sec|seconds?)?|(after|before)\s+[cC]\d+)\s*$"#, options: [.regularExpression, .caseInsensitive]), Stretch.isID(String(s[..<r.lowerBound])) {
                let w = s[r].split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
                (given["clip"], given[w[0].lowercased()]) = (.string(String(s[..<r.lowerBound])), .string(w[1]))
            }
            // "order": ["c6", "c2", "c4"] is the row as it should be. (One number would be a lane.)
            if let k = rest.keys.first(where: { ["order", "neworder", "cliporder", "sequence"].contains(Easing.key($0)) }), let v = rest[k], case let u = Call.unpacked(v), (u.array?.count ?? 0) > 1 || u.text?.contains(",") ?? false {
                (rest[k], rest["neworder"]) = (nil, u)
                given["clip"] = given["clip"] ?? u
            }
            // "to": "front" is a lane, not a time. (For “top” and “bottom” see `placed`.)
            if given["lane"] == nil, let w = given["to"]?.text, let l = ["front": "front", "forward": "front", "above": "front", "back": "back", "backward": "back", "behind": "back", "below": "back"][Easing.key(w)] { (given["lane"], given["to"]) = (.string(l), nil) }
            if given["lane"] == nil, let w = given["to"]?.text, w.range(of: #"^\s*(lane|track|layer)\s*-?\d+\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil { (given["lane"], given["to"]) = (.string(w), nil) }
        }, run: Editing.move),
        Op("delete_clips", .clips, .changes, "Removes clips: videos, texts, music. The main lane closes the gap", [
            .clips, Arg("ripple", .flag, "true: later clips on their lanes close up too. false: the main lane keeps a gap", aliases: ["close_gap"]), .comp,
        ], aliases: ["delete_clip", "remove_clip", "remove_clips", "delete", "remove", "clear_clips"], order: ["clip"], example: ["clip": "c2, c5"], reading: { given, rest in
            // With an effect, a mask or a transition beside it that is what goes, and not the clip.
            for (words, command, arg) in [(["effect", "effects", "effectid", "effectname", "filter"], "remove_effect", "effect"), (["mask", "masks", "maskid"], "remove_mask", "mask"), (["transition", "transitions"], "remove_transition", "transition")] {
                guard let clip = given["clip"], let k = rest.keys.first(where: { words.contains(Easing.key($0)) }), let v = rest[k], v.flag == nil, let other = Op.find(command) else { continue }
                throw Detour(op: other, args: ["clip": clip, arg: v, "except": given["except"] ?? .null, "comp": given["comp"] ?? .null], note: "“\(k)” was named, so this is \(command).")
            }
            // "lane": 1, "type": "text" without a clip are all of those, and "name": "Hello" is the clip.
            for (k, v) in rest where Editing.isAny(k, v) { rest[k] = nil }
            if given["clip"] == nil, let k = Editing.marks.compactMap({ m in rest.keys.first { Easing.key($0) == m } }).first, let w = rest[k]?.text {
                let isLane = ["lane", "layer", "track"].contains(Easing.key(k)) && Int(w) != nil
                (given["clip"], rest[k]) = (.string(isLane ? "lane \(w)" : Finder.isKind(Easing.key(w)) && !w.hasSuffix("s") ? w + "s" : w), nil)
            }
            guard let s = Stretch.long(rest) ?? Stretch(rest) else { return }
            // "from": "c2", "to": "c4" are clips, and those between them.
            if given["clip"] == nil, let a = s.from?.text, let b = s.to?.text, Stretch.isID(a), Stretch.isID(b) { given["clip"] = .string("\(a)-\(b)"); s.names.forEach { rest[$0] = nil }; return }
            // "from": 2, "to": 4 is a part of the video, whatever clips are there. (With "type": "text" beside it these are whole clips.)
            guard given["clip"].map(Editing.isAll) ?? true, !rest.keys.contains(where: { Editing.marks.contains(Easing.key($0)) }), let a = s.from, let b = s.to, let cut = Op.find("delete_range") else { return }
            s.names.forEach { rest[$0] = nil }
            let stay = given["except"].map { [$0] } ?? []
            throw Detour(op: cut, args: rest.merging(["from": a, "to": b, "keep": stay.first ?? .null, "ripple": given["ripple"]?.bool == false ? false : .null, "comp": given["comp"] ?? .null]) { $1 },
                         note: "This is a stretch of time, so it was read as delete_range: that part goes from all lanes\(stay.isEmpty ? "" : ", and what is to stay isn't cut").")
        }, run: Editing.delete),
        Op("delete_range", .clips, .changes, "Cuts a piece out of the video, on all lanes; what comes after closes up. Whole clips: delete_clips", [
            .need("from", .time, "Start of the piece, in seconds, like 4. The last five seconds: from \"end-5\" to \"end\"", aliases: ["start", "a"]), .need("to", .time, "End of the piece, in seconds", aliases: ["end", "b", "until"]),
            // (Not in the tools' definitions: small models fill in whatever they are shown, and then the piece they meant stayed.)
            Arg("keep", .clips, "Clips that aren't cut, like the music", aliases: ["except"]), .comp,
        ], aliases: ["cut_out", "remove_range"], order: ["from", "to"], example: ["from": 12, "to": 15.5], run: Editing.deleteRange),
        Op("duplicate", .clips, .changes, "Copies clips with everything on them", [
            .clips, Arg("to", .time, "Start of the copy. Without it right after the original, or over it on another lane", aliases: ["at", "start", "time"]), Arg("count", .integer, "How many copies", aliases: ["times", "copies", "n"]), .lane, .comp,
        ], aliases: ["duplicate_clip", "duplicate_clips", "copy_clip", "copy_clips", "clone"], order: ["clip", "to"], example: ["clip": "c4", "to": 12], run: Editing.duplicate),
        Op("slip", .clips, .changes, "Shows an earlier or later part of the file without moving the clip", [
            .clip, Arg("by", .text, "Seconds later in the file; negative is earlier", aliases: ["offset", "delta", "seconds"]), Arg("in", .time, "Or: the first second of the file it should show", aliases: ["source_in", "to"]), .comp,
        ], aliases: ["slip_clip"], order: ["clip", "by"], example: ["clip": "c2", "by": 1.5], run: Editing.slip),
        Op("set_lane", .clips, .changes, "Names, hides, mutes or locks a whole lane", [
            .need("lane", .integer, "0 is the main lane, 1, 2… above it, -1, -2… below", aliases: ["track", "layer", "index"]), Arg("name", .text, "What it is called", aliases: ["title"]), Arg("hidden", .flag, "Its pictures don't show", aliases: ["hide", "invisible"]),
            Arg("muted", .flag, "Its sound is off", aliases: ["mute"]), Arg("locked", .flag, "Nothing on it can be changed", aliases: ["lock"]), .comp,
        ], aliases: ["lane", "set_track", "rename_lane"], order: ["lane"], example: ["lane": 1, "name": "Titles"], run: Editing.lane),
        Op("group", .clips, .changes, "Puts clips into one clip (a nested composition), to move, animate or grade them together", [
            .clips, Arg("name", .text, "What the group is called", aliases: ["title"]), .comp,
        ], aliases: ["nest", "precompose", "group_clips", "compound", "make_composition"], order: ["clip"], example: ["clip": "c2, c3", "name": "Intro"], run: Editing.group),
        Op("ungroup", .clips, .changes, "Takes a group apart again", [.clip, .comp], aliases: ["unnest", "ungroup_clips", "decompose"], order: ["clip"], example: ["clip": "c7"], run: Editing.ungroup),
        Op("detach_audio", .clips, .changes, "Puts the sound of videos on a lane of its own, where it can be cut or moved alone. Edits of the picture take it along", [.clips, .comp],
           aliases: ["separate_audio", "extract_audio", "unlink_audio"], order: ["clip"], example: ["clip": "c1"], run: Editing.detach),
        Op("freeze_frame", .clips, .changes, "Holds one frame of a video for a while; the rest plays on after it. Slow motion: set {\"speed\": 0.5}", [
            .clip, .need("at", .time, "The moment to hold, on the timeline", aliases: ["time", "t"]), Arg("duration", .time, "How long it stands still; 2 seconds without it", aliases: ["length", "seconds"]), .comp,
        ], aliases: ["freeze", "hold_frame", "still"], order: ["clip", "at", "duration"], example: ["clip": "c1", "at": 3, "duration": 1.5], run: Editing.freeze),
        Op("reverse", .clips, .changes, "Plays clips backwards, or forwards again", [.clips, Arg("on", .flag, "true is backwards, false forwards; the other way round without it", aliases: ["reversed", "backwards"]), .comp],
           aliases: ["reverse_clip", "play_backwards"], order: ["clip"], example: ["clip": "c2"], run: Editing.reverse),
        Op("speed_ramp", .clips, .changes, "Changes how fast a video plays: slow motion, faster, or a ramp from fast to slow and back", [
            // (Who looks for slow motion comes here. As long as this had no word for one speed, a ramp was made of it.)
            .clip, Arg("speed", .number, "One speed all through: 0.5 is half speed, 2 is twice as fast", aliases: ["rate", "factor", "playback_speed", "playback_rate"]),
            Arg("style", .choice(["hero", "fast_to_slow", "slow_to_fast", "pulse"]), "A ramp instead. hero: fast, slow in the middle, fast", aliases: ["preset", "type"]),
            Arg("points", .list, "Or a ramp of your own: speeds at seconds of the clip, like {\"time\": 0, \"speed\": 2}, or at parts of its footage: {\"time\": \"50%\", \"speed\": 0.4}", aliases: ["keyframes", "ramp", "speeds", "keys"]),
            Arg("smooth", .flag, "true (default): glides from one speed to the next. false: jumps"),
            Arg("slowMotion", .choice(SlowMotion.allCases.map(\.rawValue)), "What shows between the frames of a video: opticalFlow (default) makes new ones, blendFrames mixes two, repeatFrames shows each longer"), .comp,
        ], aliases: ["ramp", "time_remap", "speed_curve", "velocity"], order: ["clip", "style"], example: ["clip": "c1", "style": "hero"], reading: { given, rest in
            // "frame_blending": true
            if given["slowMotion"] == nil, let k = rest.keys.first(where: { SlowMotionWords.names[Easing.key($0)] != nil }), let v = rest.removeValue(forKey: k) { given["slowMotion"] = SlowMotionWords.read(v, on: SlowMotionWords.names[Easing.key(k)] ?? .opticalFlow).map { .string($0.rawValue) } ?? v }
            // "start_speed" and "end_speed" are a ramp from one end of the clip to the other.
            func take(_ names: Set<String>) -> JSON? { rest.keys.first { names.contains(Easing.key($0)) }.flatMap { rest.removeValue(forKey: $0) } }
            // "ramp": "hero"
            if given["style"] == nil, let s = given["points"]?.text, !s.isEmpty, !s.contains(where: \.isNumber) { given["style"] = given.removeValue(forKey: "points") }
            Editing.liftClip(outOf: "points", &given)
            // (Which clip it is about can be told by its times. Only the program knows what lies there.)
            if given["clip"] == nil, given["points"] != nil { given["clip"] = "?" }
            guard given["points"] == nil, let a = take(["startspeed", "fromspeed", "from", "speedstart"]), let b = take(["endspeed", "tospeed", "to", "speedend"]) else { return }
            given["points"] = [["time": "0%", "speed": a], ["time": "100%", "speed": b]]
        }, run: Editing.ramp),
        Op("replace_media", .clips, .changes, "Puts another file into a clip; its place, movement and effects stay", [
            .clip, .need("media", .media, "Media id, name or full path", aliases: ["file", "path", "with", "source", "new_media"]), Arg("in", .time, "First second of the file that is used", aliases: ["source_in"]), .comp,
        ], aliases: ["replace_clip", "swap_media", "swap_clip"], order: ["clip", "media"], example: ["clip": "c2", "media": "sunset.jpg"], run: Editing.replace),
    ]
}

/// A stretch of time beside a command that has no argument for one: "from": 2, "to": 4.
struct Stretch {
    let from: JSON?, to: JSON?, names: [String]

    static func isID(_ s: String) -> Bool { s.range(of: #"^\s*[cC]\d+\s*$"#, options: .regularExpression) != nil }
    /// Whether an argument is an end of one. (Some fill in a 0 for all there is.)
    static func isEnd(_ name: String) -> Bool { starts.contains(Easing.key(name)) || ends.contains(Easing.key(name)) || both.contains(Easing.key(name)) }
    private static let starts: Set = ["from", "start", "begin", "starttime", "fromtime"], ends: Set = ["to", "end", "until", "endtime", "totime", "stop"], both: Set = ["range", "timerange", "interval", "span", "timeframe"]

    init?(_ rest: [String: JSON]) {
        func fits(_ v: JSON) -> Bool { TimeText.read(v, rate: FrameRate(30), length: 1) != nil || v.text.map { Stretch.isID($0) || Easing.key($0).hasPrefix("end") } ?? false }
        let a = rest.first { Stretch.starts.contains(Easing.key($0.key)) && fits($0.value) }, b = rest.first { Stretch.ends.contains(Easing.key($0.key)) && fits($0.value) }
        let whole = rest.first { Stretch.both.contains(Easing.key($0.key)) }, span = whole.flatMap { Call.span($0.value) }
        // "at": 2, "duration": 2
        let long = b == nil ? rest.first { ["duration", "length"].contains(Easing.key($0.key)) }.flatMap { d in Read.number(d.value).map { (d.key, $0.value) } } : nil, at = a ?? (long == nil ? nil : rest.first { ["at", "time"].contains(Easing.key($0.key)) })
        if let long, long.1 > 0, let at, let t = Read.number(at.value)?.value ?? at.value.text.flatMap({ $0.contains(":") ? TimeText.read(at.value, rate: FrameRate(30), length: 1) : nil }) { (from, to, names) = (at.value, .number((t + long.1).tidy), [at.key, long.0]); return }
        (from, to, names) = (a?.value ?? span?.from, b?.value ?? span?.to, [a?.key, b?.key, span == nil ? nil : whole?.key].compactMap { $0 })
        if names.isEmpty || [from, to].allSatisfy({ $0.map { Read.number($0)?.value == 0 } ?? true }) { return nil }
    }

    /// One end and a length beside it: "from": 1, "seconds": 2, or "to": "end-1", "length": 2. nil when both ends are there, or no length.
    static func long(_ rest: [String: JSON]) -> Stretch? {
        let a = rest.first { starts.contains(Easing.key($0.key)) } ?? rest.first { ["at", "time"].contains(Easing.key($0.key)) }, b = rest.first { ends.contains(Easing.key($0.key)) }
        guard (a == nil) != (b == nil), let end = a ?? b, let x = rest.first(where: { ["duration", "length", "seconds", "dur", "for"].contains(Easing.key($0.key)) }), x.value.text?.contains("%") != true, let d = TimeText.read(x.value, rate: FrameRate(30), length: 1), d > 0 else { return nil }
        let said = end.value.text ?? "", t = said.contains("%") ? nil : Read.number(end.value)?.value ?? (said.contains(":") ? TimeText.read(end.value, rate: FrameRate(30), length: 1) : nil)
        let other = t.map { JSON.number(max(0, a == nil ? $0 - d : $0 + d).tidy) } ?? .string("\(said)\(a == nil ? "-" : "+")\(d.tidy.short)")
        return a == nil ? Stretch(other, end.value, [end.key, x.key]) : Stretch(end.value, other, [end.key, x.key])
    }
    private init(_ from: JSON, _ to: JSON, _ names: [String]) { (self.from, self.to, self.names) = (from, to, names) }

    /// (A 0 is filled in by some for what they don't mean.)
    var isBackwards: Bool { from.flatMap(Read.number).flatMap { a in to.flatMap(Read.number).map { $0.value <= a.value } } ?? false }
}

/// Commands that change clips that are there.
enum Editing {
    /// "all" in its many forms.
    static func isAll(_ j: JSON) -> Bool { ["all", "everything", "every", "allclips", "video", "wholevideo", "thevideo", "timeline", "project"].contains(Easing.key(j.text ?? "")) }

    /// [{"clip": "c6", "time": 3, "speed": 0.5}]: the clip stands in the points. One model sent that 35 times, because the error said that a clip is missing.
    static func liftClip(outOf list: String, _ given: inout [String: JSON]) {
        func isClip(_ k: String) -> Bool { ["clip", "clipid", "clips", "clipids"].contains(Easing.key(k)) }
        guard let all = given[list].map(Call.unpacked)?.array, all.contains(where: { $0.object?.keys.contains(where: isClip) ?? false }) else { return }
        let named = all.compactMap { p in p.object?.first { isClip($0.key) }?.value.text }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        // (For two clips each has points of its own. That is another call for each.)
        guard named.count == 1, given["clip"].map({ $0.text == named[0] }) ?? true else { return }
        given["clip"] = .string(named[0])
        given[list] = .array(all.map { p in p.object.map { .object($0.filter { !isClip($0.key) }) } ?? p })
    }

    /// How to keep only a part of the video. What comes after it goes first, so that the times before it still hold.
    static func keeping(_ a: JSON, _ b: JSON, but stay: JSON = .null, _ f: Finder) -> String {
        let tail = Easing.key(b.text ?? "") == "end" ? [] : [f.offer("delete_range", ["from": b, "to": "end", "keep": stay])]
        let head = Read.number(a)?.value == 0 ? [] : [f.offer("delete_range", ["from": 0, "to": a, "keep": stay])]
        return "To keep only \(a.text ?? "that") to \(b.text ?? "that") of \(f.whole()): \((tail + head).joined(separator: ", then "))."
    }

    /// A cut with a start and an end: what is between them goes, or it is all that stays. One of the two destroys most of a clip.
    private static func either(_ s: Stretch, _ call: Call) throws -> CommandError {
        let f = try call.finder(try call.project()), named = try call["clip"].map { isAll($0) ? [] : try f.clips($0) } ?? []
        if f.comp.clips.isEmpty { return CommandError(f.roster()) }
        guard let a = s.from, let b = s.to else {
            let t = s.from ?? s.to ?? 0, end = s.to == nil ? "start" : "end", ways = named.prefix(3).map { Show.call("trim", ["clip": .string($0.id), end: t]) }
            let way = ways.isEmpty ? s.to == nil ? f.offer("delete_range", ["from": 0, "to": t]) : f.offer("trim", ["end": t]) : ways.joined(separator: ", then ")
            return CommandError("“\(s.names.first ?? end)” can mean two things here. To cut in two at that time: \(call.again(["at": t])). To let \(named.isEmpty ? f.whole() : Finder.some(Array(named.prefix(3)))) \(s.to == nil ? "begin" : "end") there: \(way).")
        }
        let two = "A cut from \(a.text ?? "") to \(b.text ?? "") can mean two things. "
        guard named.count == 1 else { return CommandError("\(two)To take that part out\(named.isEmpty ? "" : " of \(f.whole("the whole video"))"): \(f.offer("delete_range", ["from": a, "to": b])). \(keeping(a, b, f))") }
        let id = JSON.string(named[0].id), from = try f.time(a, "from"), to = try f.time(b, "to")
        do {
            let part = try stretch(of: id, from, to, f, call), x = JSON.number(part.from.tidy), y = JSON.number(part.to.tidy)
            return CommandError("\(two)To take that part out: \(Show.call("delete_range", ["clip": id, "from": x, "to": y])). To keep only that part: \(Show.call("trim", ["clip": id, "start": x, "end": y])).")
        } catch {
            // (Of a clip on another lane it says how that goes, and of one that doesn't run then which part of the video it is.)
            let said = Show.error(error), lanes = "delete_range cuts all lanes. "
            return CommandError(said.hasPrefix(lanes) ? "\(two)\(said.dropFirst(lanes.count)) To keep only that part: \(Show.call("trim", ["clip": id, "start": a, "end": b]))." : said)
        }
    }

    /// The call that takes only something of a clip away and leaves the clip, by what a call names beside it.
    static func only(_ name: String, _ v: JSON?, _ clip: JSON, _ f: Finder) -> String? {
        var w = Set(Op.words(name))
        if !w.isDisjoint(with: ["only", "part", "what", "remove", "delete", "target"]), let s = v?.text { w.formUnion(Op.words(s)) }
        guard w.isDisjoint(with: ["keep", "without", "except", "exclude", "preserve", "not", "no", "leave", "retain"]), let clips = try? f.clips(clip), !clips.isEmpty else { return nil }
        func way(_ words: Set<String>, _ what: String, _ op: String, _ args: [String: JSON]) -> String? { w.isDisjoint(with: words) ? nil : "To take only \(clips.count == 1 ? "its" : "their") \(what) away: \(Show.call(op, .object(args)))." }
        // (Its sound can be on a lane of its own. A clip that is a sound has none beside itself.)
        let own = f.comp.clips.filter { k in k.kind == .audio && k.link != nil && clips.contains { $0.link == k.link } }
        if clips.allSatisfy({ $0.kind == .video || $0.kind == .comp }), let s = way(["audio", "sound", "sounds"], "sound", own.isEmpty ? "set" : "delete_clips", own.isEmpty ? ["clip": clip, "set": ["muted": true]] : ["clip": .string(own.map(\.id).joined(separator: ", "))]) { return s }
        return way(["effect", "effects", "filter", "filters"], "effects", "remove_effect", ["clip": clip, "effect": "all"]) ?? way(["transition", "transitions"], "transitions", "remove_transition", ["clip": clip])
            ?? way(["animation", "animations", "keyframe", "keyframes", "movement"], "movement", "clear_animation", ["clip": clip]) ?? way(["mask", "masks"], "masks", "remove_mask", ["clip": clip])
    }

    /// What says beside “clip”, or instead of it, which clips are meant. The most exact comes first.
    static let marks = ["name", "text", "content", "title", "label", "media", "file", "type", "kind", "cliptype", "mediatype", "lane", "layer", "track"]
    /// "type": "clip" and "lane": "all" say nothing.
    static func isAny(_ mark: String, _ v: JSON) -> Bool { ["type", "kind", "cliptype", "lane", "layer", "track"].contains(Easing.key(mark)) && ["clip", "clips", "layer", "item", "element", "object", "any", "all"].contains(Easing.key(v.text ?? "")) }

    /// "c3 “beach.mov”: scale 100% → 120%". Clips that changed in the same way share a line.
    static func said(_ list: [(clip: ID, changes: [String])], _ c: Comp?) -> String {
        var groups: [(ids: [ID], text: String)] = []
        for x in list {
            let t = x.changes.map { s in c.map { placed(s, x.clip, $0) } ?? s }.joined(separator: ", ")
            if let i = groups.firstIndex(where: { $0.text == t }) { groups[i].ids.append(x.clip) } else { groups.append(([x.clip], t)) }
        }
        let lines = groups.prefix(20).map { g -> String in
            let names = c.map { c in Titles.grouped(g.ids.compactMap(c.clip), c).map(\.name) } ?? g.ids
            let who = "\(names.prefix(8).joined(separator: ", "))\(names.count > 8 ? " and \(names.count - 8) more" : "")"
            // (Several of them “arrive with Fade In (their first 0.5 s)”.)
            let text = names.count == 1 ? g.text : g.text.replacingOccurrences(of: #"(^|, )(arrive|leave)s with "#, with: "$1$2 with ", options: .regularExpression).replacingOccurrences(of: #"\(its (first|last) "#, with: "(their $1 ", options: .regularExpression)
            return "\(who.hasPrefix("the ") ? "T" + who.dropFirst() : who): \(text)"
        }
        return lines.joined(separator: "\n") + (groups.count > 20 ? "\n… and \(groups.count - 20) more" : "")
    }

    /// Where a clip is at the end: the next one of the list, or a new speed of its own, can have moved it once more.
    private static func placed(_ s: String, _ id: ID, _ c: Comp) -> String {
        guard s.contains("–") || s.hasPrefix("moved to "), let k = c.clip(id).map({ Titles.asOne($0, c, free: true) }) else { return s }
        let all = Titles.parts(id, c), some = Titles.free(all, c), title = some.allSatisfy(Carrier.isOne) ? all : some, lane = title.isEmpty ? Show.lane(k.lane) : String(Titles.lanes(title).dropFirst(3)), span = #"[\d.]+–[\d.]+ s"#
        return s.replacingOccurrences(of: "((^|, )moved to (\(span) on )?)(the main lane|lanes? -?\\d+( to -?\\d+)?)", with: "$1\(lane)", options: .regularExpression)
            .replacingOccurrences(of: "((^|, )(moved to |moved \\(|[\\d.]+ s (→ [\\d.]+ s )?long (as before )?\\())\(span)", with: "$1\(Show.span(k))", options: .regularExpression)
    }

    static func data(_ ids: [ID], _ more: [String: JSON] = [:]) -> JSON {
        var d: [String: JSON] = ["clip": .str(ids.first), "clips": .list(ids)]
        d.merge(more) { _, b in b }
        return .object(d)
    }

    /// How long the video is now, or the group that the clips are in, when that changed.
    static func length(_ old: Double, _ c: Comp?, _ p: Project) -> String { c.map { abs($0.duration - old) > 0.004 ? " \(called($0, p)) is \(Show.time($0.duration)) long now." : "" } ?? "" }
    static func called(_ c: Comp, _ p: Project) -> String { c.id == p.main ? "The timeline" : "“\(c.name)”" }

    /// The clip that plays a group stays as long as it is when the group gets longer or shorter: what is new at the end is never seen then, or the last
    /// picture stands still. With `old` only what has changed since. `made`: how long groups were that didn't exist then.
    static func outgrown(_ p: Project, since old: Project? = nil, made: [ID: Double] = [:]) -> [Check.Item] {
        p.comps.filter { $0.id != p.main }.flatMap { c -> [Check.Item] in
            let was = old?.comp(c.id)?.duration ?? made[c.id], e = c.frame, isSound = !c.clips.contains { $0.kind != .audio }
            if let was, abs(was - c.duration) < e / 2 { return [] }
            return p.comps.flatMap { o in o.clips.filter { $0.kind == .comp && $0.comp == c.id && $0.enabled && !$0.hasTimeCurve }.compactMap { k -> Check.Item? in
                let end = k.sourceIn + k.sourceDuration, long = (c.duration - k.sourceIn) / k.speed, isLong = end > c.duration + e, rest = Show.seconds(k.duration - max(0, long)), side = k.reversed ? "first" : "last"
                // (Who shows only a part of it wants no more.)
                guard isLong || end < c.duration - e && end > (was ?? .infinity) - e else { return nil }
                let from = k.sourceIn > e ? " from \(Show.time(k.sourceIn)) of its group on" : "", pace = k.speed == 1 ? "" : " at \(k.speed.tidy.short)× speed"
                let what = c.duration < e ? "empty" : !isLong ? "\(Show.seconds(c.duration)) long now, so what comes after \(Show.time(end)) in it is never seen" : "only \(Show.seconds(c.duration)) long, so \(isSound ? "nothing is heard in its \(side) \(rest)" : "its \(side) picture stands still for \(rest)")"
                var way: [String: JSON] = ["op": long > e ? "trim" : "delete_clips", "project": .string(p.id), "clip": .string(k.id)]
                if long > e { way[k.reversed ? "out" : "duration"] = .number((k.reversed ? c.duration : long).tidy) }
                return Check.Item(text: "\(k.label) runs \(Show.seconds(k.duration))\(pace)\(from), but the group it plays is \(what).", clips: [k.id], time: k.start + (k.reversed ? 0 : max(0, min(long, k.duration))), fix: k.locked || o.lane(k.lane).locked ? Optional<JSON>.none : .object(way))
            } }
        }
    }

    /// A transition is never longer than the clips it joins. Where one of them got shorter so did it, and nothing but its length in the outline said so.
    static func shortened(_ p: Project, since old: Project) -> [String] {
        let all = p.comps.flatMap { c -> [(what: String, place: String, now: Double, was: Double, by: Clip)] in
            guard let was = old.comp(c.id), was.clips != c.clips else { return [] }
            let before = Timeline.transitions(was), e = c.frame / 2
            return Timeline.transitions(c).compactMap { w in
                let long = w.end - w.start
                // (Somebody can have asked for a shorter one.)
                guard let k = [w.from, w.to].compactMap(c.clip).min(by: { $0.duration < $1.duration }), k.duration < long + e else { return nil }
                let v = before.first { v in
                    guard v.transition.type == w.transition.type else { return false }
                    if v.owner == w.owner && v.atStart == w.atStart || v.to != nil && v.to == w.to { return true }
                    // (The end of a clip that was cut in two is a new clip.)
                    return was.clip(w.owner) == nil && v.atStart == w.atStart && v.transition == w.transition && c.clip(v.owner).map { (v.atStart ? $0.transitionIn : $0.transitionOut) == nil } ?? true
                }
                guard let v, v.end - v.start > long + e else { return nil }
                let place = w.from.flatMap { a in w.to.map { "\(a) → \($0)" } } ?? (w.to.map { "the start of \($0)" } ?? "the end of \(w.from ?? "")")
                return (EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type, place, long, v.end - v.start, k)
            }
        }
        if all.count < 3 { return all.map { "\($0.what) at \($0.place) is only \(Show.seconds($0.now)) long now instead of \(Show.seconds($0.was)): it can't be longer than \($0.by.label)." } }
        return ["\(all.count) transitions are shorter now, because none can be longer than the clips it joins: \(all.prefix(6).map { "\($0.place) \(Show.seconds($0.now)) instead of \(Show.seconds($0.was))" }.joined(separator: ", "))\(all.count > 6 ? "…" : "")."]
    }

    // MARK: set, get_clip

    /// What other commands do to a clip, named as if it were one of its properties: {"effect": "vhs", "preset": "Clean Playback"}, {"scale": 120, "look": "Noir"},
    /// {"scaleStart": 100, "scaleEnd": 120, "ease": "easyEase"}.
    static func others(_ given: [String: JSON], _ rest: [String: JSON]) -> Detour? {
        let kinds = ["effect": ["effect", "effects", "filter", "filters", "fx"], "look": ["look", "colorlook", "grade", "colorgrade", "lut"], "transition": ["transition"], "motion": ["motion", "animation"], "stack": ["stack", "effectstack"], "style": ["style", "vibe"]]
        var all = rest.merging(given["set"].map(Call.unpacked)?.object ?? [:]) { a, _ in a }, notes: [String] = [], steps: [[String: JSON]] = []
        guard let batch = Op.find("batch"), !(given["clip"]?.array?.contains { $0.object != nil } ?? false) else { return nil }
        // {"fade": true}, {"fade": "out"}. (A number is how well a clip can be seen.)
        let fade = all.keys.contains { ["motion", "animation"].contains(Easing.key($0)) } ? nil : all.keys.first { Easing.key($0) == "fade" && Motion.fade(all[$0]) != nil }
        if let fade { all["motion"] = Motion.fade(all.removeValue(forKey: fade)).map { .string($0) } }
        let found = kinds.compactMap { kind, names in all.keys.sorted().first { names.contains(Easing.key($0)) && (kind != "style" || isStyle(all[$0])) }.map { (kind: kind, name: $0) } }.sorted { $0.kind < $1.kind }
        // With a place in time the length is that of the clip, otherwise that of the movement or the transition.
        let isPlaced = all.keys.contains { ["start", "starttime", "end", "endtime", "in", "out", "speed"].contains(Easing.key($0)) }, alone = all.count == 1
        if var move = movement(&all) {
            if !isPlaced, let k = all.keys.first(where: { ["duration", "length"].contains(Easing.key($0)) }) { move["duration"] = all.removeValue(forKey: k) }
            notes.append(move["property"] == nil ? "“ease” is about keyframes, so ease was used." : "That is a movement, so animate was used.")
            steps.append(move)
        }
        var used: [String] = [], names: [String] = []
        for x in found {
            guard var v = all.removeValue(forKey: x.name).map(Call.unpacked) else { continue }
            var name = ["effect": "set_effect", "look": "apply_look", "transition": "add_transition", "motion": "apply_motion", "style": "style"][x.kind] ?? "apply_stack"
            if v == .null || v == .bool(false) || ["none", "off", "no", ""].contains(v.text?.lowercased() ?? "-") {
                // Beside other things it only says that nothing is to be added.
                guard alone else { continue }
                if x.kind == "effect" { (name, v) = ("remove_effect", "all") }
            } else if x.kind == "effect", v.text?.contains(",") ?? true { name = "add_effect" }
            guard let op = Op.find(name) else { return nil }
            let d = x.kind == "effect" ? v.text.flatMap { Words.known($0, [.filter, .audio]) } : nil
            /// Whether something beside it is meant for it, too. What a clip has itself stays with that, unless the effect has a setting of just that name.
            func belongs(_ k: String, _ w: JSON) -> Bool {
                let n = Easing.key(k), own = Setter.known.contains(n) || Titles.isCommon(k)
                if ["duration", "length"].contains(n) { return !isPlaced && op.arg(k) != nil }
                if own { return !["scale", "position", "rotation"].contains(n) && d?.allParams.contains { Easing.key($0.id) == n || Easing.key($0.name) == n } ?? false }
                return op.arg(k) != nil || d.flatMap { Settings.named(k, w, $0) } != nil
            }
            var step: [String: JSON] = [:]
            for (k, w) in all where belongs(k, w) { step[k] = w; all[k] = nil }
            step["op"] = .string(op.name); step[x.kind] = v
            steps.append(step)
            used.append(x.kind == "motion" ? fade ?? x.name : x.name); names.append(op.name == "style" ? "the command style" : op.name)
        }
        guard !steps.isEmpty || !found.isEmpty else { return nil }
        if !used.isEmpty { notes.append("\(Read.list(used.map { "“\($0)”" })) \(used.count == 1 ? "isn't a property" : "aren't properties") of a clip, so \(Read.list(names)) \(names.count == 1 ? "was" : "were") used.") }
        // (Nothing but "none": all else is set as always.)
        if steps.isEmpty { notes.append("“none” adds nothing, so \(Read.list(found.map { "“\($0.name)”" })) \(found.count == 1 ? "was" : "were") left out.") }
        if !all.isEmpty { steps.insert(["op": "set", "set": .object(all)], at: 0) }
        for i in steps.indices { for n in ["clip", "comp", "at"] { if let v = given[n] { steps[i][n] = v } } }
        let note = notes.joined(separator: " ")
        guard steps.count == 1, var one = steps.first, let op = one.removeValue(forKey: "op")?.text.flatMap(Op.find) else { return Detour(op: batch, args: ["ops": .array(steps.map { .object($0) })], note: note) }
        return Detour(op: op, args: one, note: note)
    }

    /// "chrome" and "old camcorder", but not "bold", which is one of letters.
    static func isStyle(_ v: JSON?) -> Bool { v?.text.map { Spoken.several("style", .string($0)) == nil && (!Style.read($0).parts.isEmpty || Style.isAboutLetters($0)) } ?? false }

    /// Properties that can move, in small letters.
    private static let moving = Set(ClipKind.allCases.flatMap { ClipProps.specs(for: $0) }.filter { $0.animatable && [.number, .angle, .point, .color].contains($0.kind) && $0.id != "timeRemap" }.map { Easing.key($0.id) } + ["x", "y"])

    /// {"scaleStart": 100, "scaleEnd": 120}, {"scale": {"from": 100, "to": 120, "duration": 2}}, {"scale": 120, "ease": "easyEase"}: takes them out, as a call of animate.
    /// (A start and an end color are the two of a gradient.)
    private static func movement(_ all: inout [String: JSON]) -> [String: JSON]? {
        let from: Set<String> = ["start", "from", "begin", "initial", "starting"], to: Set<String> = ["end", "to", "final", "target", "ending"]
        var ways: [String: [String: JSON]] = [:]
        for (k, v) in all where !Setter.known.contains(Easing.key(k)) {
            let w = Op.words(k)
            guard w.count > 1 else { continue }
            for (side, rest) in [(w[w.count - 1], w.dropLast()), (w[0], w.dropFirst())] where from.contains(side) || to.contains(side) {
                let p = rest.joined()
                guard let name = ClipKind.allCases.lazy.flatMap({ ClipProps.specs(for: $0) }).first(where: { Easing.key($0.id) == p })?.id ?? (["x", "y"].contains(p) ? p : nil), moving.contains(p), !p.hasSuffix("color"), !p.hasPrefix("fill") else { continue }
                ways[name, default: [:]][to.contains(side) ? "to" : "from"] = v
                all[k] = nil
                break
            }
        }
        // (“Blur” and “glow.amount” come from an effect.)
        for (k, v) in all where moving.contains(Easing.key(k)) || k.contains(".") || Setter.effect(for: k) != nil {
            let v = Call.unpacked(v)
            if let n = ways.keys.first(where: { Easing.key($0) == Easing.key(k) }) {
                // {"opacityStart": 0, "opacity": 60}: that is the end which wasn't named.
                if let side = ["to", "from"].first(where: { ways[n]?[$0] == nil }) { ways[n]?[side] = v }
                all[k] = nil
            } else if let o = v.object, v.field("from", "start", "to", "end", "keyframes") != nil, Settings.blend(v)?.angle == nil {
                // (Two colors with an angle are a gradient.)
                ways[k] = o
                all[k] = nil
            }
        }
        let ease = all.keys.first { ["ease", "easing", "interpolation", "timing"].contains(Easing.key($0)) }
        guard !ways.isEmpty || ease != nil else { return nil }
        if ways.isEmpty {
            // What has an ease goes there from where it is.
            for (k, v) in all where moving.contains(Easing.key(k)) { ways[k] = ["to": v]; all[k] = nil }
            // Alone it is for the keyframes that are there.
            if ways.isEmpty, all.count > 1 { return nil }
        }
        var step: [String: JSON] = ["op": ways.isEmpty ? "ease" : "animate"]
        if !ways.isEmpty { step["property"] = .object(ways.mapValues { .object($0) }) }
        if let ease { step["ease"] = all.removeValue(forKey: ease) }
        return step
    }

    static func set(_ call: Call) throws -> CommandResult {
        var list = call.takeRest()
        if let j = call["set"] {
            if let o = j.object { list += o.map { ($0.key, $0.value) } } else if let s = j.text { list += try pairs(s) } else { throw CommandError("“set” is an object like {\"scale\": 120, \"opacity\": 50}.") }
        }
        list.removeAll { !Missing.says($0.value, $0.name) }
        if case let f = try call.finder(call.project()), let s = Track.taken(from: &list, f) {
            if list.isEmpty, let d = try Track.meant(by: "set", s, call) { throw d }
            if let k = try f.editable().first(where: { $0.kind != .video }) { call.warn(Track.tip(s, k.id)) }
        }
        // [{"id": "c3", "opacity": 50}, {"id": "c4", "opacity": 20}]: every clip with its own values.
        typealias Settings = [(name: String, value: JSON)]
        var own: [(who: JSON, what: Settings)] = []
        for j in call["clip"]?.array ?? [] {
            let o = j.object ?? [:], what = o.filter { !["id", "clip", "clipid"].contains(Easing.key($0.key)) }
            if !what.isEmpty, what.count < o.count { own.append((who: j, what: what.map { (name: $0.key, value: $0.value) })) }
        }
        own += try rows(&list, call)
        let every: Settings = list + own.flatMap { $0.what }
        guard !list.isEmpty || !own.isEmpty else { throw CommandError("Say what to change in “set”, like {\"scale\": 120, \"opacity\": 50, \"name\": \"Intro\"}. get_clip lists all properties of a clip.") }
        let unlock = every.contains { ["locked", "lock"].contains(Easing.key($0.name)) }
        let (done, all, was, p): ([(clip: ID, changes: [String])], [ID], Comp, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try unlock ? f.clips() : f.editable(), ids = clips.map(\.id), at = call["at"]
            var done: [(clip: ID, changes: [String])] = []
            func put(_ what: Settings, _ some: [Clip]) throws {
                if what.isEmpty { return }
                done += try at.map { try Motion.key(what, at: $0, some, f, call, in: &p) } ?? Setter(call: call, comp: f.comp.id).apply(what, to: some.map(\.id), in: &p)
            }
            let long: Set = ["duration", "length"], sound = at == nil && list.contains { long.contains(Easing.key($0.name)) } ? under(clips, f.comp, call) : []
            try put(list, clips.filter { k in !sound.contains { $0.id == k.id } })
            try put(list.filter { !long.contains(Easing.key($0.name)) }, sound)
            done += try close(sound, call, f.comp.id, in: &p)
            for o in own { try put(o.what, unlock ? try f.clips(o.who) : try f.unlocked(try f.clips(o.who))) }
            let names = Array(Set(every.map(\.name))).sorted()
            return ((done, ids, f.comp, p), "Set \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? "…" : "") of \(clips.count == 1 ? "“\(clips[0].name)”" : "\(clips.count) clips")")
        }
        let now = call.edited ?? p, c = now.comp(was.id)
        if let c, let s = Tune.aside(all, every, now, c) { call.warn(s) }
        if done.isEmpty {
            // (Of all clips, those that can have it: a song has no opacity.)
            let clips = all.compactMap { c?.clip($0) }, able = clips.filter { k in every.contains { Finder.slot($0.name, k, note: { _ in }) != nil } }, now = c ?? was, some = able.isEmpty ? clips : able
            // (A size for all lines of a title is that of the title.)
            let isTitle = every.allSatisfy { s in some.allSatisfy { Titles.isSize(s.name, of: Titles.parts($0.id, now), all, isNamed: true, now) } }, all = Titles.some(isTitle ? Titles.whole(some, now) : some, now, 14)
            return CommandResult("\(call.limited ? "Nothing was changed:" : "Nothing to change:") \(all.text) \(call.limited ? all.count == 1 ? "stays as it is" : "stay as they are" : "\(all.count == 1 ? "is" : "are") like that already").", data: data(clips.map(\.id)))
        }
        if let c {
            for d in done.prefix(12) { if let k = c.clip(d.clip) { Check.place(k, now, c).forEach(call.warn) } }
            func says(_ names: Set<String>) -> Bool { every.contains { names.contains(Easing.key($0.name)) } }
            let sounds = done.compactMap { c.clip($0.clip) }.filter { $0.kind == .audio }
            if says(["volume"]), let s = sounds.lazy.compactMap(Tune.unheard).first { call.warn(s) }
            if says(["duration", "end", "length"]), !says(["fadeout"]), let s = sounds.lazy.compactMap({ outlasts($0, call) ? nil : Tune.end($0, now, c) }).first { call.warn(s) }
            // (Each of them was put at that time. Another speed makes the row shorter, and texts that were named but have none go along untold.)
            let sent = says(["start", "at", "starttime", "end", "endtime", "lane", "track", "layer"]) ? all : done.map(\.clip)
            Edits.tellMoved(was, c, but: Set(sent.flatMap { Titles.parts($0, was).map(\.id) + [$0] }), call)
            if all.count > 1, call.crossed, !(c.magnetic && all.contains { c.clip($0)?.lane == 0 }), let to = every.first(where: { ["start", "at", "starttime"].contains(Easing.key($0.name)) }), case let s = call.otherwise("To move them together, as far from each other as they were", Show.call("move", same(call, ["to": to.value]))), !s.isEmpty { call.warn("Each of them starts at that time now.\(s)") }
        }
        return CommandResult(said(done, c) + "." + length(was.duration, c, now), data: data(all))
    }

    /// Whether a clip was told about already because it goes on after the last picture. (The call that ends it there lets it fade out, too.)
    private static func outlasts(_ k: Clip, _ call: Call) -> Bool { call.outlasting.contains { $0.contains("\"\(k.id)\"") } }

    /// The clips of this call, without what it leaves out, in another one.
    private static func same(_ call: Call, _ more: [String: JSON]) -> JSON {
        .object(more.merging(["clip": call["clip"] ?? "all"]) { a, _ in a }.merging(call["except"].map { ["except": $0] } ?? [:]) { a, _ in a })
    }

    /// Words for the lines of a title: {"texts": ["Ben", "Chef"]}, as add_title takes them, or {"name": "Ben", "role": "Chef"}, as its design calls them.
    /// Of a text that stands alone “texts” are its lines.
    private static func rows(_ list: inout [(name: String, value: JSON)], _ call: Call) throws -> [(who: JSON, what: [(name: String, value: JSON)])] {
        // {"texts": {"name": "Ben", "role": "Chef"}} says of each which line it is, [{"text": "Ben"}, {"text": "Chef"}] only the order.
        if let i = list.firstIndex(where: { ["texts", "lines", "fields"].contains(Easing.key($0.name)) }), case let v = Call.unpacked(list[i].value), case let boxes = v.object.map({ [$0] }) ?? (v.array ?? []).compactMap({ Call.unpacked($0).object }), !boxes.isEmpty {
            if let l = Read.lines(v) { list[i].value = .list(l) } else if boxes.count == v.array?.count ?? 1, case let o = boxes.flatMap({ $0.sorted { $0.key < $1.key } }), o.allSatisfy({ (Adding.lineNames.contains(Easing.key($0.key)) || Easing.key($0.key) == "title") && $0.value.text != nil }) { list.replaceSubrange(i...i, with: o.map { ($0.key, $0.value) }) }
        }
        let all = list.firstIndex { ["texts", "lines", "fields"].contains(Easing.key($0.name)) }, some = list.filter { Adding.lineNames.contains(Easing.key($0.name)) && $0.value.text != nil }
        guard all != nil || !some.isEmpty else { return [] }
        let f = try call.finder(call.project()), named = try f.clips(), title = Titles.parts(named.first?.id ?? "", f.comp)
        let main = named.allSatisfy { k in title.contains { $0.id == k.id } } ? Titles.main(title) : nil, use = main.flatMap { TitleUse.find($0.id, in: f.comp) }, fields = use?.preset.fields ?? []
        /// (The number of a countdown has keyframes, all made from the first one.)
        func clip(_ i: Int) -> ID? { use?.clip(of: i) ?? (i == 0 ? use?.clips.first { use?.counts($0) ?? false } : nil) }
        if let i = all, case let v = Call.unpacked(list[i].value), var words = v.array.map({ $0.compactMap(\.text) }) ?? v.text.map({ [$0] }), !words.isEmpty {
            let lines = fields.indices.compactMap(clip)
            // "Ben | Chef", as add_title reads it.
            if words.count == 1, case let parts = words[0].split(whereSeparator: { $0 == "|" || $0.isNewline }).map({ $0.trimmingCharacters(in: .whitespaces) }), parts.count > 1, parts.count == lines.count { words = parts }
            guard words.count > 1, let main else { list[i] = ("text", words.count == 1 ? .string(words[0]) : v); return [] }
            guard lines.count == words.count else {
                throw CommandError("The words of this title are in \(Finder.some(title.filter { $0.kind == .text })). Each is changed by itself, like \(Show.call("set", ["clip": .string(main.id), "text": .string(words[0])])).")
            }
            list.remove(at: i)
            return zip(lines, words).map { (.string($0), [("text", .string($1))]) }
        }
        var out: [(who: JSON, what: [(name: String, value: JSON)])] = []
        for s in some {
            let k = Easing.key(s.name)
            // (Beside a name a “title” is what somebody does.)
            let isNamed = some.contains { $0.name != s.name && Easing.key($0.name) == Easing.key(fields.first?.name ?? "") }
            // (“title” alone is for the text that is named.)
            if Read.wording.contains(k), some.count == 1, named.contains(where: { $0.kind == .text }) { continue }
            guard let i = fields.firstIndex(where: { Easing.key($0.name) == k }) ?? (Adding.second.contains(k) && fields.count > 1 ? 1 : ["title", "headline"].contains(k) && some.count > 1 ? isNamed && fields.count > 1 ? 1 : 0 : nil), let id = clip(i) else { continue }
            list.removeAll { $0.name == s.name }
            out.append((.string(id), [("text", s.value)]))
            // (Clips have a name as well, which nobody sees in the picture.)
            if k == "name" { call.warn("“name” was read as the words of \(id), the line “\(fields[i].name)” of this title.") }
        }
        return out
    }

    /// "scale=120, opacity=50" or "scale: 120; opacity: 50"
    static func pairs(_ s: String) throws -> [(name: String, value: JSON)] {
        let parts = s.split(whereSeparator: { ",;\n".contains($0) }).map(String.init)
        return try parts.map { p in
            guard let i = p.firstIndex(where: { "=:".contains($0) }) else { throw CommandError("“set” is an object like {\"scale\": 120, \"opacity\": 50}, not “\(s)”.") }
            return (p[..<i].trimmingCharacters(in: .whitespaces), .string(p[p.index(after: i)...].trimmingCharacters(in: .whitespaces)))
        }
    }

    static func get(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p), clips = try f.clips(), c = f.comp
        if clips.count > 8 { call.warn("That is \(clips.count) clips; these are the first 8.") }
        let list = Array(clips.prefix(8))
        return CommandResult(list.map { about($0, p, c) }.joined(separator: "\n\n"), data: ["clip": .string(list[0].id), "clips": .array(list.map { JSON.from($0) })])
    }

    /// Everything about a clip as text.
    static func about(_ k: Clip, _ p: Project, _ c: Comp) -> String {
        var out = ["\(k.label): \(k.what) on \(Show.lane(k.lane)), \(Show.span(k)) (\(Show.seconds(k.duration)))"]
        if let m = p.item(k.media) {
            out.append("source: \(Summary.line(m, uses: 1, gone: Places.file(m, project: p.id) == nil))")
            if k.kind.hasSourceTime {
                let h = Timeline.handles(k, in: p), left = h.before.isFinite ? "; \(Show.seconds(h.before)) more before, \(Show.seconds(h.after)) after" : ""
                out.append("plays \(!k.hasTimeCurve ? "\(Show.span(k.sourceIn, k.sourceIn + k.sourceDuration)) of the file at \(k.speed.short)× speed\(k.reversed ? ", backwards" : "")" : Edits.shown(k).isStill ? "one picture of the file all the time, the one at \(Show.time(Edits.shown(k).from))" : "\(Show.span(Edits.shown(k).from, Edits.shown(k).to)) of the file with a speed ramp")\(left)")
            }
        } else if let x = p.comp(k.comp) { out.append("plays composition \(x.id) “\(x.name)” (\(Show.time(x.duration)), \(Read.count(x.clips.count, "clip")))") }
        if k.kind.isVisual, k.kind != .adjustment, k.kind != .null, let b = Sizing.box(k, p, c, at: k.start + k.duration / 2), case let s = b.max - b.min { out.append("size in the frame: \(Int(s.x.rounded()))×\(Int(s.y.rounded())) px of \(c.width)×\(c.height)") }
        let own = k.specs.filter { $0.id != "timeRemap" || k.props["timeRemap"] != nil }
        for s in own { if let q = k.props[s.id] { out.append("\(s.id): \(Show.prop(q, s, full: true))") } }
        let rest = own.filter { k.props[$0.id] == nil }.map { s in "\(s.id) \(s.kind == .color && s.def.color.a == 0 ? "none" : (s.describe(s.def).isEmpty ? "none" : s.describe(s.def)))" }
        if !rest.isEmpty { out.append("not changed: \(rest.joined(separator: ", "))") }
        let flags = ["blend \(k.blend.rawValue)", [.video, .image, .comp].contains(k.kind) ? "fit \(k.fit.rawValue)" : "", k.playsVideo(in: p) ? "slowMotion \(k.slowMotion.rawValue)" : "", k.motionBlur ? "motion blur" : "", k.muted ? "muted" : "", k.enabled ? "" : "switched off", k.locked ? "locked" : "", k.solo ? "solo" : "",
                     k.parent.map { "follows \($0)" } ?? "", k.matte.map { "shows \($0.inverted ? "outside" : "inside") \($0.clip)" } ?? "", k.color.map { "label \($0)" } ?? "", k.effects.isEmpty ? "no effects" : ""].filter { !$0.isEmpty }
        out.append(flags.joined(separator: ", "))
        for e in k.effects {
            let d = EffectRegistry.shared[e.type]
            let set = (d?.allParams ?? []).map { s in "\(s.id) \(Show.prop(e.params[s.id] ?? Prop(s.def), s, full: true))" }
            out.append("effect \(Show.effect(e, k))\(d.map { " (\($0.id))" } ?? " (unknown)")\(e.enabled ? "" : ", off")\(e.mask.map { ", inside mask \($0)" } ?? ""): \(set.joined(separator: ", "))")
        }
        for m in k.masks { out.append("mask \(m.id) “\(m.name)” \(m.shape.rawValue), \(m.mode.rawValue)\(m.inverted ? ", inverted" : "")\(m.enabled ? "" : ", off"): \(ClipProps.mask.filter { m.props[$0.id] != nil || ["center", "size"].contains($0.id) }.map { "\($0.id) \(Show.prop(m.props[$0.id] ?? Prop($0.def), $0, full: true))" }.joined(separator: ", "))") }
        // (As long as it is with these clips, which can be shorter than it was made.)
        let long = Timeline.transitions(c).filter { $0.owner == k.id }.reduce(into: [Bool: Double]()) { $0[$1.atStart] = $1.end - $1.start }
        for (t, w, isIn) in [(k.transitionIn, "starts", true), (k.transitionOut, "ends", false)] { if let t { out.append("\(w) with transition \(EffectRegistry.shared[t.type]?.name ?? t.type), \(Show.seconds(long[isIn] ?? t.duration)), \(t.ease)") } }
        if let h = Carrier.of(Titles.parts(k.id, c)), h.id != k.id { out.append("all of its title moves with \(h.id): \(h.specs.compactMap { s in h.props[s.id].map { "\(s.id) \(Show.prop($0, s, full: true))" } }.joined(separator: ", "))") }
        if let n = k.notes { out.append("notes: \(n)") }
        return out.joined(separator: "\n")
    }

    // MARK: Cutting

    static func split(_ call: Call) throws -> CommandResult {
        guard let j = call["at"] else { throw CommandError("Say where to cut.") }
        // (Times of a start and an end, see `reading`.)
        if let s = j.object.flatMap(Stretch.init) { throw try either(s, call) }
        let word = Easing.key(j.text ?? ""), scenes = ["scenes", "scene", "shots", "scenecuts"].contains(word)
        // Shots are looked for before the change, because it can take a while.
        var found: [ID: [Double]] = [:]
        if scenes {
            let p = try call.project(), f = try call.finder(p)
            let clips = try call.has("clip") ? f.clips() : f.comp.clips.filter { $0.kind == .video }
            for m in Set(clips.compactMap(\.media)).compactMap({ p.item($0) }) where m.kind == .video { found[m.id] = try m.scenes ?? Analysis.scenes(m, project: p.id) }
            if found.isEmpty { throw CommandError("Only videos have shots to cut at. \(f.roster())") }
        }
        var there = ""
        let (parts, along, cuts, comp, p): ([ID], [ID], Int, ID, Project) = try call.edit { p in
            for (id, s) in found { if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].scenes = s } }
            // (What is in a group is cut there.)
            let f = try call.finder(p), named = try call.has("clip") ? f.editable() : nil, c = f.here().comp, all = c.clips.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
            var times: [Double] = [], shares: [JSON] = []
            switch word {
            case _ where scenes: break
            case "beats", "beat", "everybeat", "bars", "bar", "everybar":
                times = try f.beats(word, bars: word.contains("bar"))
            case "markers", "marker", "everymarker":
                times = c.markers.filter { $0.kind != .beat }.map(\.t)
                if times.isEmpty { throw CommandError("There are no markers on the timeline. Add some with add_markers.") }
            default:
                // A share is one of each clip that is named, else one of the video.
                let all = Read.several(j)
                if call.has("clip") { shares = all.filter { $0.text?.hasSuffix("%") ?? false } }
                times = try all.filter { !shares.contains($0) }.map { try f.time($0, "at") }
            }
            var clips: [Clip]
            /// What begins or ends there.
            func edge(_ t: Double, _ row: [Clip]) -> String? {
                let ends = row.filter { abs($0.start - t) < c.frame * 0.51 || abs($0.end - t) < c.frame * 0.51 }
                return ends.first.map { k in "\(ends.count > 1 ? "\(Read.list(ends.map(\.label))) meet" : "\(k.label) \(abs(k.start - t) < c.frame * 0.51 ? "begins" : "ends")") at \(Show.time(t)) already" }
            }
            if let named { clips = named } else if scenes { clips = try f.unlocked(all.filter { $0.kind == .video }) } else {
                // Without a clip it is what one sees there: the main lane, or else what lies on top.
                // (Where two of its clips meet already the cut is there. The same call once more went on with the words, and then with the music.)
                let row = Timeline.lane(0, of: c)
                let hit = times.flatMap { t -> [Clip] in
                    if let s = edge(t, row) { there = s; return [] }
                    let on = all.filter { $0.start < t - 1e-6 && $0.end > t + 1e-6 }
                    return on.first { $0.lane == 0 }.map { [$0] } ?? on.max { $0.lane < $1.lane }.map { [$0] } ?? []
                }
                clips = hit.reduce(into: []) { a, k in if !a.contains(where: { $0.id == k.id }) { a.append(k) } }
                if clips.isEmpty, !there.isEmpty { return (([], [], 0, c.id, p), "Split") }
                if clips.isEmpty { throw CommandError("There is nothing to cut at \(times.map(Show.time).joined(separator: ", ")). \(f.roster())") }
                clips = try f.unlocked(clips)
            }
            func inside(_ k: Clip, _ at: [Double]) -> [Double] { at.filter { $0 > k.start + c.frame * 0.5 && $0 < k.end - c.frame * 0.5 } }
            // Seconds from its own start are meant only where nothing of what is named runs at that time.
            let runs = clips.contains { !inside($0, times).isEmpty }
            if !runs, !scenes, shares.isEmpty {
                // Where one of it begins or ends the cut is there, and the other times can be cuts between its parts. (“all” once more at the same time cut the song somewhere else.)
                let own = times.filter { t in clips.contains { edge(t, [$0]) != nil } }, asked = Read.several(j).count == times.count ? times : own
                let rows = Set(clips.filter { k in own.contains { edge($0, [k]) != nil } }.map(\.lane)).sorted { abs($0) < abs($1) }.map { Timeline.lane($0, of: c) }
                let met = asked.compactMap { t in rows.lazy.compactMap { edge(t, $0) }.first }
                if let one = met.first, met.count == asked.count {
                    there = met.count == 1 ? one : "clips begin or end at \(Read.list(asked.map(Show.time))) already"
                    // (Seconds of the clip may have been meant.)
                    if asked.count == 1, clips.count == 1, case let (k, t) = (clips[0], asked[0]), k.start > max(0, t - c.frame / 2), !inside(k, [k.start + t]).isEmpty { there += ". For \(Show.seconds(t)) after the start of \(k.id): \(call.again(["at": .number((k.start + t).tidy)]))" }
                    return (([], [], 0, c.id, p), "Split")
                }
            }
            var here: [(t: Double, clip: Int)] = []
            for (i, k) in clips.enumerated() {
                var at = scenes ? (found[k.media ?? ""] ?? []).map { s in k.reversed ? k.end - (s - k.sourceIn) / k.speed : k.start + (s - k.sourceIn) / k.speed } : times
                if !shares.isEmpty {
                    // (A title is one thing, however its lines come in.)
                    var whole = k
                    if case let t = Titles.parts(k.id, c), let a = t.map(\.start).min(), let b = t.map(\.end).max() { (whole.start, whole.duration) = (a, b - a) }
                    here += inside(k, try shares.map { whole.start + (try f.time($0, "at", in: whole)) }).map { ($0, i) }
                }
                let on = inside(k, at)
                if on.isEmpty, !runs, !scenes, !at.isEmpty, at.allSatisfy({ $0 > 0 && $0 < k.duration }), k.start > 0 {
                    // Counted from the start of the clip, as many do.
                    call.warn("\(k.id) runs from \(Show.time(k.start)) to \(Show.time(k.end)), so \(at.map(Show.time).joined(separator: ", ")) was counted from its start.")
                    at = at.map { $0 + k.start }
                } else { at = on }
                here += at.map { ($0, i) }
            }
            // (Cut around what is locked in it a title would come apart.)
            for (title, _) in Titles.each(clips.indices.filter { i in here.contains { $0.clip == i } }.map { clips[$0] }, c) where title.contains(where: c.isLocked) {
                here.removeAll { h in title.contains { $0.id == clips[h.clip].id } }
                let why = Titles.held(title, title.filter(c.isLocked), "be cut", f)
                if here.isEmpty { throw why }
                call.warn(Show.error(why))
            }
            // From the left to the right through all of them: linked clips that are cut at the same time stay together on both sides.
            var parts = clips.map { [$0.id] }
            let old = Set(all.map(\.id))
            /// A clip can have been cut by the cut of another one, like a matte with its picture: then its next part is there already.
            func goOn(_ i: Int) {
                while let c = p.comp(c.id), let k = c.clip(parts[i].last), let n = c.clips.first(where: { n in !old.contains(n.id) && n.lane == k.lane && abs(n.start - k.end) < c.frame * 0.51 && !parts.contains { $0.contains(n.id) } }) { parts[i].append(n.id) }
            }
            for (t, i) in here.sorted(by: { ($0.t, $0.clip) < ($1.t, $1.clip) }) {
                goOn(i)
                guard let now = p.comp(c.id), let k = parts[i].last, let n = Timeline.blade(k, at: t, comp: c.id, in: &p) else { continue }
                parts[i].append(n)
                Timeline.blade(Edits.partners([k], now).subtracting(parts.flatMap { $0 }), at: t, comp: c.id, in: &p)
            }
            for i in parts.indices { goOn(i) }
            let cuts = parts.reduce(0) { $0 + $1.count - 1 }
            if cuts == 0 {
                if scenes { throw CommandError("\(Finder.some(clips)) \(clips.count == 1 ? "is" : "are") one shot from start to end: there is nothing to cut.") }
                throw CommandError("\(Finder.some(clips)) \(clips.count == 1 ? "isn't" : "aren't") running at \(times.prefix(6).map(Show.time).joined(separator: ", ")): \(clips.prefix(6).map { "\($0.id) \(Show.span($0))" }.joined(separator: ", ")).")
            }
            // (What a time names in a group is not what one sees there: that is the group.)
            if named == nil, let (k, all) = f.inside.first, let g = clips.first(where: { g in all.contains { $0.id == g.id } }) {
                call.onceDone("\(k.label) is in \(g.label), so that was cut and \(k.id) stayed whole.\(times.count == 1 ? call.otherwise("If \(k.id) was meant", call.again(["clip": .string(k.id)])) : "")")
            }
            // (What shows through one of them, or hangs on it, was cut with it.)
            let hit = clips.indices.filter { parts[$0].count > 1 }, made = hit.flatMap { parts[$0] }, along = p.comp(c.id)?.clips.map(\.id).filter { !old.contains($0) && !made.contains($0) } ?? []
            // (A title is cut once, however many clips it is made of.)
            let now = p.comp(c.id) ?? c, was = Titles.whole(hit.map { clips[$0] }, c), had = Titles.grouped(was, c).count, has = Titles.grouped(Titles.whole(made.compactMap(now.clip), now), now).count
            if Finder.ids(call["clip"]) != nil, case let rest = clips.filter({ k in !was.contains { $0.id == k.id } }), !rest.isEmpty { call.warn("\(Finder.some(rest)) \(rest.count == 1 ? "isn't running there and stayed as it is" : "aren't running there and stayed as they are").") }
            return ((made, along, max(1, has - had), c.id, p), cuts == 1 ? "Split “\(clips[hit[0]].name)”" : "Split into \(made.count) clips")
        }
        if parts.isEmpty { return CommandResult("Nothing was cut: \(there).", data: data([])) }
        guard let c = p.comp(comp) else { return CommandResult("Done.") }
        let all = Titles.whole(parts.compactMap(c.clip), c), list = Titles.grouped(all, c), more = along.compactMap(c.clip).filter { k in !all.contains { $0.id == k.id } }
        let linked = more.isEmpty ? "" : " What belongs to it was cut there too: \(Finder.some(more)) \(more.count == 1 ? "is" : "are") new."
        return CommandResult("Cut \(cuts == 1 ? "once" : "\(cuts) times"): \(list.prefix(24).map { "\($0.name) \($0.span)" }.joined(separator: ", "))\(list.count > 24 ? " and \(list.count - 24) more" : "").\(linked)", data: data(parts, ["clip": .str(parts.count == cuts + 1 && cuts > 1 ? parts[1] : parts.last)]))
    }

    /// "clip": "c2 from 1 to 3", "c2 audio": what stands behind the id of a clip says that only a part of it is to go. (A line of an outline has the
    /// clip's own times there, and more of it in brackets.)
    private static func part(_ call: Call) throws -> (clip: ID, times: Stretch)? {
        guard let j = call["clip"], case let f = try call.finder(call.project()), case let list = j.array?.compactMap(\.text) ?? j.text.map(f.each) ?? [] else { return nil }
        for all in list {
            // ("the audio of c2", "c2's audio")
            let s = all.replacingOccurrences(of: #"^\s*(.+?)\s+(of|from|on|in)\s+([cC]\d+)\s*$"#, with: "$3 $1", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: #"^(\s*[cC]\d+)['’]s\s"#, with: "$1 ", options: [.regularExpression, .caseInsensitive])
            guard let r = s.range(of: #"^\s*[cC]\d+(?=[\s:(])"#, options: .regularExpression), let k = try? f.clip(.string(s[r].trimmingCharacters(in: .whitespaces))), !f.comp.clips.contains(where: { Easing.key($0.name) == Easing.key(all) }) else { continue }
            let own = [k.name, k.says].filter { !$0.isEmpty }.map { "|\\b\(NSRegularExpression.escapedPattern(for: $0))\\b" }.joined()
            // (“c4, the last clip” is all of it.)
            let said = s[r.upperBound...].replacingOccurrences(of: #"“[^”]*”|"[^"]*"|\[[^\]]*\]|\{[^}]*\}|<[^>]*>|\b(first|second|middle|last|end) (clip|video|shot|scene|text|title|image|photo|picture|one)\b"# + own, with: " ", options: [.regularExpression, .caseInsensitive]), w = Op.words(said), times = Finder.times(said)
            func has(_ words: String...) -> Bool { w.contains(where: words.contains) }
            // (“c2 and its audio” is more than c2.)
            if said.range(of: #"^\s*(and|with|including|plus|&|\+)\s"#, options: [.regularExpression, .caseInsensitive]) != nil || f.owns(times, k).ends { continue }
            func only(_ d: [String: JSON]) -> (clip: ID, times: Stretch)? { list.count == 1 ? Stretch(d).map { (k.id, $0) } : nil }
            if times.count == 2, said.range(of: #"\d\s*(s|sec|seconds)?\s*(-|–|to|until|and)\s*\d"#, options: .regularExpression) != nil, let t = only(["from": .string(times[0]), "to": .string(times[1])]) { return t }
            if times.count == 1, has("from", "after", "since", "before", "until", "till"), let t = only([has("before", "until", "till") ? "to" : "from": .string(times[0])]) { return t }
            // "the last 2 seconds of c2", "c2 first half"
            let long = times.first.flatMap { TimeText.read(.string($0), rate: f.comp.rate, length: f.comp.duration) } ?? (has("half") ? k.duration / 2 : has("second") ? 1 : 0), isLate = has("last", "end", "ending") || has("second") && has("half")
            if times.count < 2, isLate || has("first", "start", "beginning"), long > 0, long < k.duration, let t = only(["from": .number((isLate ? k.end - long : k.start).tidy), "to": .number((isLate ? k.end : k.start + long).tidy)]) { return t }
            // "c5 e8", "c5 glow": an effect on it.
            let effect = k.effects.first { e in w.contains(e.id) || w.filter { $0 != "the" }.joined() == Easing.key(k.called(e)) }.map { "To take only that effect off: \(Show.call("remove_effect", ["clip": .string(k.id), "effect": .string($0.id)]))." }
            let way = effect ?? Editing.only(said, nil, .string(k.id), f), isPart = has("first", "last", "half", "part", "start", "beginning", "end", "ending", "middle", "rest", "second", "seconds") || w.contains { $0.range(of: #"^e\d+$"#, options: .regularExpression) != nil } || times.count > 1 && !f.owns(times, k).all || has("from", "after", "since", "before", "until", "till") && !times.isEmpty
            guard way != nil || isPart else { continue }
            let whole = list.count == 1 ? JSON.string(k.id) : .string(list.compactMap { t in t.range(of: #"[cC]\d+"#, options: .regularExpression).map { String(t[$0]) } }.joined(separator: ", "))
            throw CommandError("Nothing was deleted: “\(all)” \(way == nil ? "can mean" : "is") only a part of \(k.label)\(way == nil ? ", which runs from \(Show.time(k.start)) to \(Show.time(k.end))" : ""). \(way ?? "To take a part out: \(k.lane == 0 && k.kind != .audio ? f.offer("delete_range", ["from": "<start>", "to": "<end>"]) : "\(Show.call("split", ["clip": .string(k.id), "at": "<start>, <end>"])), then delete_clips with that part").") To delete all of \(list.count == 1 ? "it" : "them"): \(call.again(["clip": whole])).")
        }
        return nil
    }

    /// Both ends and no clip are about a part of the video. Is it what stays, or what goes?
    private static func part(_ call: Call, _ f: Finder) -> CommandError? {
        let c = f.comp, all = c.duration, e = c.frame / 2, stay = call["except"] ?? call.takeRest { Easing.key($0) == "keep" }.first?.value ?? .null
        func second(_ j: JSON) -> Double? { TimeText.read(j, rate: c.rate, length: all) }
        /// Counted from the end.
        func late(_ j: JSON) -> Bool { j.text.map { Easing.key($0).hasPrefix("end") && !$0.lowercased().contains("end of") } ?? false }
        guard all > 0, let end = call["end"] ?? call["out"] else { return nil }
        let last: JSON = end.text.map { $0.hasPrefix("-") ? .string("end\($0)") : end } ?? end
        guard var a = call["start"] ?? call["in"] ?? call["duration"].flatMap(second).flatMap({ d in second(last).flatMap { $0 > d ? JSON.number(($0 - d).tidy) : nil } }) else { return nil }
        var b = last
        if let x = second(a), let y = second(b), y > 0, x > y { (a, b) = (b, a) }
        let head = "trim needs “clip”: which one to make shorter."
        if let x = second(a), x > all - e { return CommandError("\(head) \(Show.big(f.whole("the whole video"))) is only \(Show.seconds(all)) long.") }
        let isOver = second(b).map { $0 > all - e } ?? false
        if isOver, second(a).map({ $0 < e }) ?? false { return CommandError("\(head) \(a.text ?? "0") to \(b.text ?? "the end") is all of \(f.whole()).") }
        if isOver, !late(b) { b = "end" }
        var ways: [String] = []
        // (Nothing goes from "end-2" to a time that is counted from the front, and nothing has to be done for a video that ends at its end or before.)
        if !late(last), !(second(last).map { $0 > all - e } ?? false) { ways.append("To let \(f.whole("the whole video")) end at \(end.text ?? "that"): \(f.offer("delete_range", ["from": last, "to": "end", "keep": stay])).") }
        if late(a) == late(last) || !late(a) { ways = [keeping(a, b, but: stay, f)] + ways + ["To take \(a.text ?? "that") to \(b.text ?? "that") out of it: \(f.offer("delete_range", ["from": a, "to": b, "keep": stay]))."] }
        return CommandError("\(head) \(ways.joined(separator: " "))")
    }

    static func trim(_ call: Call) throws -> CommandResult {
        guard call.has("clip") else {
            let f = try call.finder(call.project()), all = f.comp.duration
            if let e = part(call, f) { throw e }
            var way = ""
            if let d = call["duration"].flatMap({ TimeText.read($0, rate: f.comp.rate, length: all) }), d > 0 {
                way = " “duration” is the new length of a clip."
                if d < all - f.comp.frame { way += " For \(f.whole("a video")) of \(Show.seconds(d)): \(f.offer("trim", ["end": .number(d.tidy)]))." } else { way += " \(Show.big(f.whole("the whole video"))) is \(Show.seconds(all)) long." }
                if d < all / 2 { way += " To take its last \(Show.seconds(d)) off: \(f.offer("trim", ["end": .string("-\(d.tidy.short)")]))." }
            }
            throw CommandError("Say which “clip” to trim.\(way) \(f.roster())")
        }
        guard ["start", "end", "duration", "in", "out"].contains(where: call.has) else { throw CommandError("Say what to trim: a new “start” or “end” (times on the timeline), a “duration”, or “in” and “out” (seconds of the file).") }
        // "clip": "c2, c4, c6", "duration": "3, 2, 4" is one for each.
        if let l = call["duration"].map(Read.several), l.count > 1, let batch = Op.find("batch") {
            let f = try call.finder(call.project()), all = call["clip"].map(isAll) ?? false, named = all ? Timeline.lane(0, of: f.comp).filter { !Timeline.isGap($0) } : try f.clips()
            guard named.count == l.count else { throw CommandError("“duration” has \(l.count) lengths for \(Read.count(named.count, "clip")). One is for all of them; otherwise each needs its own.") }
            let more = Dictionary(call.takeRest().map { ($0.name, $0.value) }) { a, _ in a }
            throw Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": .array(zip(named, l).map { k, d in .object(call.asked.merging(more) { a, _ in a }.merging(["op": "trim", "clip": .string(k.id), "duration": d]) { $1 }) })], note: "Each of these clips got a length of its own.")
        }
        /// What is left when both ends are cut, on the timeline as it was.
        var middle: (from: Double, to: Double, clip: Clip)?, late: Clip?, soft: [String] = []
        // "fadeOut": 2 beside a new end: music that is to end softly there.
        let fades = call.takeRest { ["fadein", "fadeout", "fade"].contains(Easing.key($0)) }.map { (name: Easing.key($0.name) == "fade" ? "fadeOut" : $0.name, value: $0.value) }
        let (done, ids, comp, old, p): ([(clip: ID, changes: [String])], [ID], ID, Double, Project) = try call.edit { p in
            let f = try call.finder(p), ripple = try call.flag("ripple") ?? false, named: [Clip]
            do { named = try f.editable() } catch let e as CommandError {
                // ("main_lane_clip_86", "last clip": what is there at that time is a clip with a name.)
                guard let w = call["clip"]?.text, f.isUnknown(w), let t = try? f.moment("end"), !["start", "in", "out", "duration"].contains(where: call.has), let k = Timeline.lane(0, of: f.comp).first(where: { $0.contains(t) && t > $0.start + f.comp.frame / 2 }), !k.locked, !f.comp.lane(0).locked else { throw e }
                throw CommandError("\(e) At \(Show.time(t)) it is \(k.label) (\(Show.span(k))): \(Show.call("trim", ["clip": .string(k.id), "end": .number(t.tidy)])).")
            }
            // A title counts once.
            var titles: Set<ID> = []
            var clips = named.filter { k in let t = Titles.parts(k.id, f.comp); return t.isEmpty || !titles.contains(k.id) && titles.formUnion(t.map(\.id)) == () }
            // One end for clips that play one after the other: it is that of the last one.
            if clips.count > 1, !["start", "in", "out", "duration"].contains(where: call.has), let s = call["end"]?.text ?? call["end"]?.string(), !s.hasPrefix("-"), !s.hasPrefix("+"), !s.hasPrefix("−"), clips.allSatisfy({ $0.lane == 0 }), let last = clips.max(by: { $0.start < $1.start }), let t = try f.moment("end") {
                if t >= last.end - f.comp.frame / 2 { throw CommandError("\(last.label) ends at \(Show.time(last.end)), so nothing of these clips is after \(Show.time(t)). To take the last seconds off \(f.whole()): \(f.offer("trim", ["end": "-<seconds>"])). To make each of them shorter: \(Show.call("trim", same(call, ["duration": "<seconds>"]))).") }
                guard t > last.start else { throw CommandError("\(Finder.some(clips)) play one after the other, so they can't all end at \(Show.time(t)).\(t > f.comp.frame ? " To let \(f.whole("the whole video")) end there: \(call["except"].map { f.offer("delete_range", ["from": .number(t.tidy), "to": "end", "keep": $0]) } ?? f.offer("trim", ["end": .number(t.tidy)]))." : "") To make each of them shorter: \(Show.call("trim", same(call, ["duration": "<seconds>"]))).") }
                call.warn("These clips play one after the other, so it is the last one, \(last.id), that ends at \(Show.time(t)).")
                clips = [last]
            }
            if clips.count > 1, call.has("start") || call.has("in") || call.has("out") {
                // (A part of the video is one that lies in it and isn't all of it.)
                let all = f.comp.duration, e = f.comp.frame, stay = call["except"] ?? .null
                let part = [call["start"] ?? call["in"], call["end"] ?? call["out"]].compactMap { $0.flatMap { try? f.time($0, "start") } }.map { min(max(0, $0), all) }.sorted()
                var ways = ""
                if part.count == 2, part[1] > part[0] + e, part[0] > e || part[1] < all - e {
                    let a = JSON.number(part[0].tidy), b: JSON = part[1] < all - e ? .number(part[1].tidy) : "end"
                    ways = " \(keeping(a, b, but: stay, f)) To take that part out instead: \(f.offer("delete_range", ["from": a, "to": b, "keep": stay]))."
                }
                throw CommandError("Several clips can only get a “duration” or a relative “end” together. Trim them one by one, or in a batch.\(ways)")
            }
            let under = call.has("duration") ? Editing.under(clips, f.comp, call) : []
            clips.removeAll { k in under.contains { $0.id == k.id } }
            var done: [(clip: ID, changes: [String])] = []
            let own = Set(clips.map(\.id))
            for one in clips {
                guard let now = p.comp(f.comp.id), var k = now.clip(one.id) else { continue }
                let title = Titles.parts(k.id, now)
                if !title.isEmpty {
                    if let e = Titles.stuck(title, "be trimmed", f) { if clips.count == 1 { throw e }; call.warn("\(e)"); continue }
                    // (It is the time of those that get another one.)
                    let free = try f.unlocked(title), from = free.map(\.start).min() ?? k.start, to = free.map(\.end).max() ?? k.end
                    k.start = from; k.duration = to - from
                    let (a, b) = try edges(k, f, call)
                    guard b > a else { throw CommandError("The title would be empty: its end (\(Show.time(b))) has to be after its start (\(Show.time(a))).") }
                    if let t = try Titles.trim(free, start: a, end: b, call, f.comp.id, in: &p) { done += free.map { ($0.id, [t]) } }
                    continue
                }
                var (a, b) = try edges(k, f, call)
                // Both ends at once: what the source doesn't have is left out first, or a length would be named that isn't the one it gets.
                let room = Timeline.handles(k, in: p).after
                if a > k.start + 1e-6, b > k.end + room + f.comp.frame {
                    call.warn("There is no more of its source, so \(k.id) ends where that does. Slow it down (speed) or freeze its last frame to fill the time.")
                    b = k.end + room
                }
                guard b > a else { throw CommandError("\(k.label) would be empty: it is at \(Show.span(k)), so its end can't be \(Show.time(b)) with a start of \(Show.time(a)).\(k.duration < f.comp.frame * 1.5 ? "" : " To make it shorter say how long it should be: \(Show.call("trim", ["clip": .string(k.id), "duration": .number(k.duration < 1 ? (k.duration / 2).tidy : (k.duration * 0.75 * 10).rounded() / 10)])).")") }
                middle = clips.count == 1 && a > k.start + 0.05 && b < k.end - 0.05 ? (a, b, k) : nil
                var said: [String] = [], along: Set<ID> = []
                // Another place altogether: each end alone would stop at the clip that lies between, so it goes to a lane that is free all the way.
                if k.lane != 0 || !now.magnetic, abs(a - k.start) > now.frame / 2, abs(b - k.end) > now.frame / 2, a < k.start || b > k.end,
                   case let set = Edits.partners([k.id], now).union([k.id]), !Timeline.isFree(k.lane, min(a, k.start), max(b, k.end), in: now, except: set) {
                    let free = Timeline.freeLane(from: k.lane, min(a, k.start), max(b, k.end), in: now, down: k.lane < 0, except: [k.id])
                    Edits.change(k.id, f.comp.id, in: &p) { $0.lane = free }
                    k.lane = free
                }
                // An earlier part of its file, and no room to begin earlier: it stays where it is and shows that part.
                if call.has("in"), call.has("out") || call.has("duration"), !k.reversed, k.lane != 0 || !now.magnetic,
                   a < (Timeline.lane(k.lane, of: now).filter { $0.end < k.start + now.frame / 2 }.map(\.end).max() ?? 0) - now.frame / 2 {
                    let own = Edits.source(k, now)
                    Timeline.slip(Set(own + [k.id]), by: a - k.start, comp: f.comp.id, in: &p)
                    (a, b) = (k.start, b + k.start - a)
                    along.formUnion(own)
                    said.append("another part")
                }
                // An earlier part of its file: the end can't go to before the start, so the start goes first.
                let first = b < k.start + f.comp.frame
                if first { _ = try Setter.trim(k, atStart: true, to: a, ripple: ripple, except: own, along: &along, call, f.comp.id, in: &p).map { said.append($0) } }
                if abs(b - k.end) > 1e-6, let n = p.comp(f.comp.id)?.clip(k.id) { _ = try Setter.trim(n, atStart: false, to: first ? max(n.start + now.frame, n.start + b - k.start + n.duration - k.duration) : b, ripple: ripple, except: own, along: &along, call, f.comp.id, in: &p).map { said.append($0) } }
                if !first, abs(a - k.start) > 1e-6, let n = p.comp(f.comp.id)?.clip(k.id) { _ = try Setter.trim(n, atStart: true, to: n.start + a - k.start, ripple: ripple, except: own, along: &along, call, f.comp.id, in: &p).map { said.append($0) } }
                // (The other lane was for the way. Where the clip is now its own one can be free.)
                if k.lane != one.lane, let c = p.comp(f.comp.id), let n = c.clip(k.id), n.lane == k.lane, Timeline.isFree(one.lane, n.start, n.end, in: c, except: [k.id]) { Edits.change(k.id, c.id, in: &p) { $0.lane = one.lane } }
                Spot.settle(one, call, f.comp.id, in: &p)
                guard let n = p.comp(f.comp.id)?.clip(k.id), !said.isEmpty else { continue }
                let seen = Edits.shown(n), src = (n.kind.hasSourceTime && !seen.isStill ? ", plays \(Show.span(seen.from, seen.to)) of the \(n.kind == .comp ? "group" : "file")" : "") + (said.contains { $0.hasSuffix("along") } ? ", its movement goes along" : "")
                if n.kind == .audio, k.start < 0.05, n.start > 0.5 { late = n }
                let long = abs(n.duration - k.duration) < now.frame / 2 ? "\(Show.seconds(n.duration)) long as before" : "\(Show.seconds(k.duration)) → \(Show.seconds(n.duration)) long"
                done.append((k.id, ["\(long) (\(Show.span(n)))\(src)\(Edits.with(along.subtracting([k.id])))"]))
            }
            done += try close(under, call, f.comp.id, in: &p)
            if !fades.isEmpty { soft = try Setter(call: call, comp: f.comp.id).apply(fades, to: clips.map(\.id), lenient: true, in: &p).first?.changes ?? [] }
            return ((done, (clips + under).map(\.id), f.comp.id, f.comp.duration, p), clips.count == 1 ? "Trim “\(clips[0].name)”" : "Trim \(clips.count) clips")
        }
        if done.isEmpty { return CommandResult(soft.isEmpty ? call.limited ? "Nothing was changed: \(ids.count == 1 ? "\(ids[0]) stays as long as it is" : "they stay as long as they are")." : "Nothing to trim: it is that long already." : "It is that long already. New is: \(Read.list(soft)).", data: data(ids)) }
        if soft.isEmpty, let c = p.comp(comp), let s = ids.lazy.compactMap({ c.clip($0) }).compactMap({ outlasts($0, call) ? nil : Tune.end($0, p, c) }).first { call.warn(s) }
        // Not everybody who cuts something wants to keep the middle.
        if let m = middle, let c = p.comp(comp) {
            // (On its lane alone it is cut there: delete_range takes the pictures along. In a group a sound can be on the main lane, too.)
            let way = m.clip.lane == 0 && m.clip.kind != .audio ? Finder.offer("delete_range", ["from": .number(m.from.tidy), "to": .number(m.to.tidy), "keep": call["except"] ?? .null], c, p)
                : "\(Show.call("split", ["clip": .string(m.clip.id), "at": .string("\(m.from.tidy.short), \(m.to.tidy.short)")])), then delete_clips with that part"
            call.warn("This part is what stays; the rest of the clip is gone.\(call.otherwise("If it should go and the rest stay", way))")
        }
        Edits.tellMoved(call.base?.comp(comp), p.comp(comp), but: Set(ids), call)
        if let late { call.warn("\(late.label) starts at \(Show.time(late.start)) now, and before that it is silent. To hear this part from the start: \(Show.call("move", ["clip": .string(late.id), "to": 0])).") }
        return CommandResult(said(done, p.comp(comp)) + (soft.isEmpty ? "" : ", \(soft.joined(separator: ", "))") + "." + length(old, p.comp(comp), p), data: data(ids, middle.map { ["kept": [.number($0.from), .number($0.to)]] } ?? [:]))
    }

    /// Sound that plays under several pictures, when “all” clips get one length: that is about the pictures, and the sound ends with the last one.
    private static func under(_ clips: [Clip], _ c: Comp, _ call: Call) -> [Clip] {
        guard call["clip"].map(isAll) ?? false else { return [] }
        let row = clips.filter { $0.lane == 0 && $0.kind.isVisual }
        return clips.filter { k in k.kind == .audio && row.filter { min($0.end, k.end) - max($0.start, k.start) > 0.1 }.count > 1 }
    }

    private static func close(_ under: [Clip], _ call: Call, _ comp: ID, in p: inout Project) throws -> [(clip: ID, changes: [String])] {
        var done: [(clip: ID, changes: [String])] = []
        for k in under {
            guard let c = p.comp(comp), let n = c.clip(k.id), case let end = Edits.pictureEnd(c), end > n.start + c.frame else { continue }
            var along: Set<ID> = []
            let t = n.end > end + c.frame / 2 ? try Setter.trim(n, atStart: false, to: end, along: &along, call, comp, in: &p) : nil
            call.warn("\(k.label) plays under several pictures, so it \(t == nil ? "stayed as it was" : "ends with the last one, at \(Show.time(end))").")
            if let t { done.append((k.id, [t])) }
        }
        return done
    }

    /// The new start and end of a clip on the timeline, before others close up.
    private static func edges(_ k: Clip, _ f: Finder, _ call: Call) throws -> (Double, Double) {
        var a = k.start, b = k.end
        func source(_ t: Double) -> Double { let m = Edits.moment(of: t, in: k); return k.hasTimeCurve ? f.comp.snapToFrame(m) : m }
        /// "+0.5" and "-1" move an edge from where it is.
        func shifted(_ name: String, _ now: Double) -> Double? {
            guard let s = call[name].flatMap({ $0.text ?? $0.string() })?.trimmingCharacters(in: .whitespaces), let sign = s.first, "+-−".contains(sign),
                  let d = TimeText.read(.string(String(s.dropFirst())), rate: f.comp.rate, length: k.duration) else { return nil }
            return sign == "+" ? now + d : now - d
        }
        let moved = (start: shifted("start", k.start), end: shifted("end", k.end))
        if moved.start != nil || moved.end != nil { a = moved.start ?? a; b = moved.end ?? b }
        // (On the magnetic main lane an earlier start makes the clip longer, and all that follows makes room.)
        if a < -1e-6, k.lane != 0 || !f.comp.magnetic { throw CommandError("\(k.id) begins at \(Show.time(k.start)), so it can't begin \(Show.seconds(k.start - a)) earlier: nothing comes before the start of the timeline.") }
        let first = moved.start == nil ? try call["start"].map { try f.time($0, "start") } : nil, last = moved.end == nil ? try call["end"].map { try f.time($0, "end") } : nil
        // (An earlier start alone is one, when there is footage for it: that is how sound begins before its picture.)
        let earlier = last == nil && first.map { k.start - $0 <= Timeline.handles(k, in: f.project).before + 1e-6 } ?? false
        // (A time between two frames is the frame that is next to it: sent again it is still the start.)
        let e = f.comp.frame * 0.51, odd = !call.has("in") && (first.map { $0 < k.start - e && $0 >= 0 && !earlier || $0 > k.end - e } ?? false) || !call.has("out") && (last.map { $0 >= 0 && $0 < k.start + e } ?? false)
        // Not a time in this clip: then the seconds of its file are meant, or those from its start.
        let full = Timeline.sourceLength(k, in: f.project) ?? k.duration
        if odd, k.start > 0, first ?? 0 < full, last ?? full <= full + 0.02 {
            let own = k.kind.hasSourceTime && k.kind != .comp && !Edits.shown(k).isStill
            call.warn("\(k.id) runs from \(Show.time(k.start)) to \(Show.time(k.end)) on the timeline, so \([first, last].compactMap { $0 }.map(Show.time).joined(separator: "–")) was read as seconds of \(own ? "its file (“in” and “out” do that)" : "the clip").")
            a = first.map { own ? source($0) : k.start + $0 } ?? a
            b = last.map { own ? source($0) : k.start + $0 } ?? b
        } else {
            if let first { guard first >= 0 else { throw CommandError("“start” is before the start of the timeline.") }; a = first }
            if let last { b = last }
        }
        let d = try shifted("duration", k.duration) ?? f.length("duration"), inRow = k.lane == 0 && f.comp.magnetic, place = first.flatMap { s in last.map { $0 - s } }
        if k.kind.hasSourceTime {
            let long = Timeline.sourceLength(k, in: f.project)
            /// ("end-2" and "50%" are those of the file, too.)
            func second(_ name: String) throws -> Double? {
                guard let j = call[name] else { return nil }
                if let long, let s = j.text?.lowercased(), s.hasPrefix("end") || s.hasSuffix("%"), let t = Finder.second(j, rate: f.comp.rate, length: long) { return t }
                return try f.time(j, name)
            }
            let i = try shifted("in", k.sourceIn) ?? second("in"), o = try shifted("out", k.sourceIn + k.sourceDuration) ?? second("out")
            // "in": 3, "out": 6 of a clip that is at 3–8 and whose file has five seconds.
            if let o, let long, o > long + f.comp.frame, o < k.end + f.comp.frame, i ?? k.start > k.start - f.comp.frame, i ?? 0 < o, !["start", "end"].contains(where: call.has) {
                call.warn("“in” and “out” are seconds of the file, which is only \(Show.seconds(long)) long. So \(Show.span(i ?? k.start, o)) was read as times on the timeline (“start” and “end”).")
                return (i ?? a, try f.length("duration").map { (i ?? a) + $0 } ?? o)
            }
            if let i, let long, i > long - f.comp.frame { throw CommandError("“in” is a second of its file, which is \(Show.seconds(long)) long, so it can't be \(Show.time(i)). Times on the timeline are “start” and “end”, and a new length is “duration”.") }
            if k.hasTimeCurve, let s = i ?? o, case let was = Edits.shown(k) {
                if was.isStill { throw Edits.noPart(k, s) }
                if let i, i < was.from - f.comp.frame || i > was.to - f.comp.frame / 2 { throw CommandError("\(Edits.ramp(k)), so it can't be cut at its second \(i.tidy.short). To let it begin there: \(Show.call("set", ["clip": .string(k.id), "set": ["in": .number(i.tidy)]])).") }
                if let o, o > was.to + f.comp.frame { call.warn("\(Edits.ramp(k)).") }
                if k.playsBackwards { return (o.map(source) ?? a, i.map(source) ?? b) }
            }
            if let i { if k.reversed { b = k.end - (i - k.sourceIn) / k.speed } else { a = source(i) } }
            if let o { if k.reversed { a = k.end - (o - k.sourceIn) / k.speed } else { b = source(o) } }
            // (Half a frame is no change: the same second again would go one on.)
            if i != nil || o != nil { if abs(a - k.start) < e { a = k.start }; if abs(b - k.end) < e { b = k.end } }
            // A second of the file and a time on the timeline can be two places. (The same number twice is one of the file. In the row of the main lane the
            // start is no choice, so there both times say how long it is to be.)
            func differ(_ s: Double?, _ t: Double?, _ now: Double) -> Bool { s.flatMap { s in t.map { abs($0 - now) > e && abs($0 - s) > e } } ?? false }
            let got = d ?? b - a, isOther = d == nil && place.map { abs($0 - got) > e } ?? false, head = k.reversed ? o : i, tail = k.reversed ? i : o
            let isLate = differ(head, first, inRow ? k.start : a) || inRow && head != nil && tail == nil && isOther, isLong = d == nil && differ(tail, last, inRow ? (first ?? k.start) + got : b)
            if isLate || isLong {
                let rest = ((long ?? .infinity) - (i ?? 0)) / k.speed, want = min(d ?? place ?? got, rest), names = isLate ? (k.reversed ? "out" : "in", "start") : (k.reversed ? "in" : "out", "end")
                let said = isLate && isLong ? "“in” and “out” say something else than “start” and “end”, so “start” and “end” were left out." : "“\(names.0)” and “\(names.1)” say different things, so “\(names.1)” was left out."
                var way = ""
                // (The file can end before both of them. Then it gets that long anyway.)
                if let i, let s = first, !k.reversed, !k.hasTimeCurve, want > f.comp.frame / 2, !inRow || abs(want - min(got, rest)) > e {
                    let part: [String: JSON] = ["in": .number(i.tidy), "duration": .number(want.tidy)]
                    way = inRow ? " To play \(Show.seconds(want)) of it from \(Show.time(i)) on: \(Show.call("set", ["clip": .string(k.id), "set": .object(part)]))."
                        : " To play it from \(Show.time(i)) of its file at \(Show.span(s, s + want)): \(Show.call("set", ["clip": .string(k.id), "set": .object(part.merging(["start": .number(s.tidy)]) { $1 })]))."
                }
                call.onceDone(said + way)
            }
        } else if call.has("in") || call.has("out") {
            // Without a file it is the clip's own time that counts: from 0 to “out” is how long it gets.
            let from = try call["in"].map { try f.time($0, "in", in: k) } ?? 0
            // (Counted from its end: "-2" takes two seconds off.)
            guard let to = try call["out"].map({ try f.time($0, "out", in: k) }).map({ $0 < 0 ? $0 + k.duration : $0 }), from < f.comp.frame, to > f.comp.frame else {
                // ("in": 0.5, "out": 3.5 of a text of three seconds: it should be there.)
                let there = try call["in"].map { try f.time($0, "in") }, until = try call["out"].map { try f.time($0, "out") }, inRow = k.lane == 0 && f.comp.magnetic
                // (In the row of the main lane it can't be put at a time.)
                let way = there.flatMap { a in until.map { b in b <= a ? "" : inRow ? " To let it last \(Show.seconds(b - a)): \(Show.call("trim", ["clip": .string(k.id), "duration": .number((b - a).tidy)]))." : abs(b - a - k.duration) < f.comp.frame ? " To have it at \(Show.span(a, b)): \(Show.call("move", ["clip": .string(k.id), "to": .number(a.tidy)]))."
                    : " To have it at \(Show.span(a, b)): \(Show.call("set", ["clip": .string(k.id), "set": ["start": .number(a.tidy), "duration": .number((b - a).tidy)]]))." } } ?? ""
                throw CommandError("\(k.label) is \(k.article) clip: it has no file to trim in time. Use “duration”.\(way)")
            }
            b = a + to
            if !call.has("duration") { call.warn("\(k.id) has no file, so “out” was read as its length.") }
        }
        if let d {
            // "end": 84, "duration": 2 of a clip that ends at 86: these are the two seconds that come off.
            if call.has("end"), b < k.end, abs(k.end - b - d) < f.comp.frame, abs(a + d - b) > f.comp.frame {
                call.warn("The new end is \(Show.seconds(d)) before the old one, so “duration” was read as what comes off, not as the new length.")
                return (a, b)
            }
            if let n = ["end", "out"].first(where: call.has), abs(n == "end" && inRow ? (place ?? b - a) - d : a + d - b) > f.comp.frame { call.warn("“duration” and “\(n)” say different things, so “\(n)” was left out: \(["start", "in"].contains(where: call.has) ? "" : "the start stays, and ")the length is \(Show.seconds(d)).") }
            b = a + d
        }
        return (a, b)
    }

    // MARK: Moving, copying, removing

    /// Two clips change places: in the row of the main lane each goes where the other was, elsewhere they exchange lane and start.
    private static func swap(_ call: Call, with other: JSON) throws -> CommandResult {
        let (a, b, along, p, comp): (ID, ID, Set<ID>, Project, ID) = try call.edit { p in
            let f = try call.finder(p), c = f.comp, both = try f.unlocked([try f.clip(), try f.clip(other)]).sorted { $0.start < $1.start }
            var along: Set<ID> = []
            guard both.count == 2, both[0].id != both[1].id else { throw CommandError("Two different clips can change places, not one with itself.") }
            if let t = both.first(where: { !Titles.parts($0.id, c).isEmpty }) { throw CommandError("\(t.label) is part of a title of several clips, which has no place in a row to exchange. Move it as a whole: \(Show.call("move", ["clip": .string(t.id), "to": 5])).") }
            let a = both[0], b = both[1]
            if a.lane == 0, b.lane == 0, c.magnetic {
                let row = Timeline.lane(0, of: c).map(\.id), last = row.firstIndex(of: b.id).map { row[max(0, $0 - 1)] }
                func whole(_ k: Clip) -> Set<ID> { Set([k.id]).union(Edits.partners([k.id], c)) }
                Timeline.move(whole(b), nextTo: a.id, after: false, comp: c.id, in: &p)
                if let last, last != a.id { Timeline.move(whole(a), nextTo: last, after: true, comp: c.id, in: &p) }
            } else {
                let own: Set<ID> = [a.id, b.id], apart = a.lane != b.lane || a.start + b.duration <= b.start + 1e-6
                // Their sound goes along, as far as they do. (When the two are linked to each other it is both of theirs, and stays.)
                let theirs = a.link != nil && a.link == b.link ? [] : [(a, b), (b, a)].flatMap { k, o in Edits.partners([k.id], c).subtracting(own).compactMap(c.clip).map { (clip: $0, start: c.snapToFrame($0.start + o.start - k.start)) } }
                along = Set(theirs.map(\.clip.id))
                guard a.lane != 0 && b.lane != 0 || !c.magnetic, apart, theirs.allSatisfy({ $0.start > -1e-6 && ($0.clip.lane != 0 || !c.magnetic) }), Timeline.isFree(b.lane, b.start, b.start + a.duration, in: c, except: own), Timeline.isFree(a.lane, a.start, a.start + b.duration, in: c, except: own) else {
                    throw CommandError("\(a.label) (\(Show.span(a)), \(Show.lane(a.lane))) and \(b.label) (\(Show.span(b)), \(Show.lane(b.lane))) can't simply change places: there is no room for one of them. Move each with “to” and “lane”.")
                }
                Edits.change(a.id, c.id, in: &p) { ($0.start, $0.lane) = (b.start, b.lane) }
                Edits.change(b.id, c.id, in: &p) { ($0.start, $0.lane) = (a.start, a.lane) }
                var there = p.comp(c.id) ?? c
                there.clips.removeAll { along.contains($0.id) }
                for x in theirs {
                    var k = x.clip
                    k.start = x.start
                    if !Timeline.isFree(k.lane, k.start, k.end, in: there) { k.lane = Timeline.freeLane(from: k.lane, k.start, k.end, in: there, down: k.lane < 0) }
                    there.clips.append(k)
                    Edits.change(k.id, c.id, in: &p) { $0 = k }
                }
            }
            return ((a.id, b.id, along, p, c.id), "Swap “\(a.name)” and “\(b.name)”")
        }
        let now = [b, a].compactMap { p.comp(comp)?.clip($0) }
        Edits.tellMoved(call.base?.comp(comp), p.comp(comp), but: Set(now.map(\.id)).union(along), call)
        Spot.tellUnseen(now.map(\.id) + along, since: call.base?.comp(comp), call, comp, in: p)
        return CommandResult("Changed places: \(now.map { "\($0.label) \(Show.span($0))" }.joined(separator: ", "))\(along.isEmpty ? "" : ", \(along.allSatisfy { p.comp(comp)?.clip($0)?.kind == .audio } ? "their sound" : "what is linked to them") with them (\(Show.ids(along.sorted { ($0.count, $0) < ($1.count, $1) })))").", data: Editing.data(now.map(\.id)))
    }

    /// "to": "top right" and {"x": 100, "y": 50} are places in the picture, not times.
    private static func placed(_ call: Call) throws -> Detour? {
        let to = call["to"].map(Call.unpacked), xy = call.takeRest { ["x", "y"].contains(Easing.key($0)) }, word = Easing.key(to?.text ?? "")
        func isSide(_ j: JSON) -> Bool { Read.number(j) != nil || j.text.flatMap(ParamSpec.namedSpot) != nil }
        let isPlace = to?.object?.keys.contains { ["x", "y"].contains(Easing.key($0)) } ?? to?.array.map { $0.count == 2 && $0.allSatisfy(isSide) } ?? (to?.text.flatMap(ParamSpec.namedSpot) != nil)
        guard isPlace || !xy.isEmpty else { return nil }
        // (What fills the frame has its place in the row: “top” is a lane then, and “middle” a time.)
        if xy.isEmpty, !call.has("lane"), ["top", "bottom", "middle", "center", "centre"].contains(word), try call.finder(call.project()).editable().contains(where: { $0.lane == 0 && $0.kind != .text }) {
            if word == "top" || word == "bottom" { call.forget("to"); call.put(.string(word), as: "lane") }
            return nil
        }
        let what: [String: JSON] = isPlace ? ["position": to ?? .null] : Dictionary(xy.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        let said = isPlace ? "\(Read.quoted(to ?? .null)) is a place" : xy.count == 1 ? "“\(xy[0].name)” is a place" : "“x” and “y” are places"
        // With a time or a lane beside it that is done, and the place is a call of its own.
        if ["lane", "by", "after", "before"].contains(where: call.has) || !isPlace && to != nil {
            if isPlace { call.forget("to") }
            let there: [String: JSON] = what.merging(["clip": call["clip"] ?? .null]) { a, _ in a }
            call.warn("\(said) in the picture, and move is about time and lanes, so \(isPlace || xy.count == 1 ? "it was" : "they were") left out. To put \(call["clip"]?.text ?? "it") there: \(Show.call("set", .object(there))).")
            return nil
        }
        // From one place to another it moves while it plays.
        if isPlace, let from = call.takeRest({ ["from", "start"].contains(Easing.key($0)) }).first { return call.handed(to: "animate", without: "to", ["property": "position", "from": from.value, "to": to ?? .null], "\(Read.quoted(to ?? .null)) is a place in the picture, so animate was used.") }
        let lane = ["top": "front", "bottom": "back"][word].map { l in call.otherwise("If \(l == "front" ? "over" : "under") the other clips was meant", Show.call("move", ["clip": call["clip"] ?? .null, "lane": .string(l)])) } ?? ""
        return call.handed(to: "set", without: "to", ["set": .object(what)], "\(said) in the picture, so set was used. move is about time and lanes.\(lane)")
    }

    static func move(_ call: Call) throws -> CommandResult {
        if let other = call.takeRest({ ["swap", "swapwith", "exchange", "exchangewith"].contains(Easing.key($0)) }).first { return try swap(call, with: other.value) }
        if let r = try reorder(call, call.takeRest { $0 == "neworder" }.first?.value) { return r }
        if let d = try placed(call) { throw d }
        guard ["to", "by", "after", "before", "lane"].contains(where: call.has) else {
            // (What is as large as the frame has no other place in it.)
            let f = try call.finder(call.project()), isSeen = try !call.has("clip") || f.clips().contains { $0.kind.isVisual && (f.scene($0).size - f.comp.size).length > 1 }
            throw CommandError("Say where: “to” (a time), “by” (seconds), “after” or “before” (another clip), or “lane”.\(isSeen ? " For its place in the picture: \(Show.call("set", ["clip": call["clip"] ?? "c1", "except": call["except"] ?? .null, "position": "top right"]))." : "")")
        }
        let (ids, along, comp, was, p): ([ID], Set<ID>, ID, Comp, Project) = try call.edit { p in
            // A title is one thing, whichever of its clips is named. What else is linked goes along.
            let f = try call.finder(p), named = try f.editable(), c = f.comp
            var whole = Titles.whole(named, c)
            // (Words are seen only while their window is there. On another lane they still are.)
            for t in Titles.each(whole, c) where ["to", "by", "after", "before"].contains(where: call.has) {
                guard let e = Titles.stuck(t.title, "be moved", f) else { continue }
                whole.removeAll { k in t.title.contains { $0.id == k.id } }
                if whole.isEmpty { throw e }
                call.warn("\(e)")
            }
            let clips = try f.unlocked(whole).sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
            guard var first = clips.first else { throw CommandError("Say which clip.") }
            let own = Set(clips.map(\.id)), along = Edits.partners(own, c), set = own.union(along)
            let up = ["up": 1, "down": -1, "higher": 1, "lower": -1][Easing.key(call["lane"]?.text ?? "")]
            // One lane further can be the row of the main lane, or beyond it. (A title goes past it as a whole.)
            if let up, c.magnetic, case let near = clips.filter({ $0.kind != .audio && $0.lane == -up && Titles.parts($0.id, c).isEmpty }), !near.isEmpty {
                let who = Titles.grouped(near, c).map(\.name), it = who.count == 1 ? "it" : "them"
                if up < 0, near.allSatisfy({ $0.kind == .adjustment }) { throw CommandError("Nothing moved: \(Read.list(who)) \(who.count == 1 ? "is" : "are") on lane 1, right above the main lane. An adjustment clip changes only what is below it.") }
                throw CommandError("Nothing moved: \(Read.list(who)) \(who.count == 1 ? "is" : "are") on lane \(-up), right \(up < 0 ? "above" : "below") the main lane. To put \(it) between the clips of the main lane, which make room for \(it): \(call.again(["lane": 0])). To put \(it) \(up < 0 ? "behind" : "in front of") the pictures: \(call.again(["lane": up < 0 ? "back" : "front"])).")
            }
            // The lane of several clips, like those of a title, is their lowest one.
            let aim = try Titles.aim(clips, up == nil ? call.lane(c, own: set) : nil, up: up, c, call), lane = aim.to
            first.lane = aim.from
            if let lane { try Finder.open(lane, c, p) }
            for side in ["after", "before"] {
                guard let j = call[side], let t = j.text, t.contains(where: { ":.".contains($0) }), let s = TimeText.read(j, rate: c.rate, length: c.duration), (try? f.clip(j)) == nil else { continue }
                throw CommandError("“\(side)” is another clip, and “\(t)” is a time. To start there: \(Show.call("move", ["clip": .string(first.id), "to": .number(s.tidy)])). Seconds later or earlier: “by”, like -0.5.")
            }
            let next = try call["after"].map { try f.clip($0) } ?? call["before"].map { try f.clip($0) }, after = call.has("after")
            if let n = next, set.contains(n.id) { throw CommandError(own.contains(n.id) ? "\(n.label) can't be moved next to itself." : "\(n.label) is linked to \(Finder.some(clips)), so they move together.") }
            // In the row of the main lane those of the main lane count, not a title that starts before them. (Sounds have no place in it.)
            let row = clips.first { $0.lane == 0 } ?? first
            if let n = next, n.lane == 0, lane ?? row.lane == 0, c.magnetic, row.lane == 0 || clips.contains(where: { $0.kind != .audio }) { Timeline.move(set, nextTo: n.id, after: after, lanes: 0 - row.lane, comp: c.id, in: &p) } else {
                var t = first.start
                if let n = next.map({ Titles.asOne($0, c) }) { t = after ? n.end : n.start - ((clips.map(\.end).max() ?? first.end) - first.start) }
                else if let j = call["to"], !call.has("by"), case let d = try f.time(j, "to"), d < 0 || j.text?.trimmingCharacters(in: .whitespaces).hasPrefix("+") ?? false {
                    // No time is before 0, so it can only be how far. So is one with a plus.
                    t += d
                    call.warn(d < 0 ? "No time is before 0, so “to”: \(Read.quoted(j)) was read as “by”: \(Show.seconds(-d)) earlier." : "“to”: \(Read.quoted(j)) was read as “by”: \(Show.seconds(d)) later.")
                } else if let x = try f.moment("to") { t = x }
                if let j = call["by"] {
                    guard let d = TimeText.read(j, rate: c.rate, length: c.duration) else { throw CommandError("“by” is a number of seconds, like 1.5 or -0.5, not \(Read.quoted(j)).") }
                    t += d
                }
                if t < 0 { call.warn("Nothing can start before 0, so it starts at 0."); t = 0 }
                // All of the main lane has nowhere to go: only the music went, out of step with the pictures.
                if c.magnetic, lane == nil, case let main = Timeline.lane(0, of: c), let head = main.first, main.allSatisfy({ set.contains($0.id) }), abs(t - first.start) > c.frame / 2 {
                    let by = t - first.start
                    throw CommandError("Nothing moved: the main lane begins at 0 and has no gaps, so all of it can't start \(Show.seconds(abs(by))) \(by > 0 ? "later. To put something in front of it: \(Show.call("add_solid", ["color": "black", "duration": .number(by.tidy), "before": .string(head.id)]))." : "earlier.")")
                }
                Timeline.move(set, by: t - first.start, lanes: (lane ?? first.lane) - first.lane, comp: c.id, in: &p)
                // A picture goes under the words of the lane it is put on. One that goes further “up”, or in front of all others, is meant to cover them.
                if lane ?? 0 < Edits.top(c) {
                    let way: Edits.Way = up == 1 && first.lane > 0 ? .over : .on
                    if clips.count == 1 { Spot.settle(first, on: lane, way: way, call, c.id, in: &p) } else { Spot.settle(clips, up: (lane ?? first.lane) - first.lane, way: way, call, c.id, in: &p) }
                }
                if let lane, let k = (clips.first { $0.lane == first.lane && $0.kind != .audio } ?? clips.first { $0.lane == first.lane }).flatMap({ p.comp(c.id)?.clip($0.id) }), k.lane != lane { call.warn(Setter.missed(lane, k)) }
                if clips.count == 1 || clips.count > named.count, let k = p.comp(c.id)?.clip(clips.count == 1 ? first.id : clips.first { $0.lane == first.lane }?.id ?? first.id) {
                    if k.lane == 0, c.magnetic, abs(k.start - t) > c.frame * 0.6 { call.warn("The main lane has no gaps: \(k.id) took its place in the row and starts at \(Show.time(k.start)), not \(Show.time(t)). Clips on other lanes can be anywhere.") }
                } else if clips.count > 1, let k = p.comp(c.id)?.clip(row.id), k.lane == 0, c.magnetic, abs(k.start - (t + row.start - first.start)) > c.frame * 0.6 {
                    call.warn("The main lane has no gaps: they took their place in the row, and \(k.id) starts at \(Show.time(k.start)), not \(Show.time(t + row.start - first.start)). Clips on other lanes can be anywhere.")
                }
            }
            // A list says in which order: ["c4", "c2"] after c6 is c6, c4, c2.
            if named.count > 1, call.has("to") || next != nil, case let u = Call.unpacked(call["clip"] ?? .null), (u.array?.count ?? 0) > 1 || u.text?.contains(",") ?? false, let c = p.comp(c.id), named.allSatisfy({ c.clip($0.id)?.lane == 0 }) { arrange(named.map(\.id), c.id, in: &p) }
            for (title, _) in Titles.each(named, c) where title.contains(where: { k in p.comp(c.id)?.clip(k.id).map { $0.start != k.start } ?? false }) { try Titles.stay(title, c, "be moved", f) }
            return ((clips.map(\.id), along, c.id, c, p), clips.count == 1 ? "Move “\(first.name)”" : "Move \(clips.count) clips")
        }
        guard let c = p.comp(comp) else { return CommandResult("Done.") }
        let stayed = ids.filter { id in was.clip(id).map { o in c.clip(id).map { $0.lane == o.lane && abs($0.start - o.start) < c.frame / 2 } ?? false } ?? false }, old = was.duration
        let now = Titles.grouped((stayed.count == ids.count ? ids : ids.filter { !stayed.contains($0) }).compactMap(c.clip), c)
        if stayed.count == ids.count {
            // (A sound lies in front of nothing.)
            let all = Set(ids).union(along), w = ids.allSatisfy { c.clip($0)?.kind == .audio } ? "" : Easing.key(call["lane"]?.text ?? ""), end = ["front", "top"].contains(w) ? "in front of" : ["back", "bottom"].contains(w) ? "behind" : nil
            return CommandResult("Nothing moved: \(now.prefix(20).map { "\($0.name) is at \($0.span) \($0.lanes)" }.joined(separator: ", ")) as before\(c.clips.allSatisfy { all.contains($0.id) } ? "" : end.map { ", \($0) everything else" } ?? "").", data: data(ids))
        }
        Edits.tellMoved(was, c, but: Set(ids).union(along), call)
        Spot.tellUnseen(ids + along, since: was, call, comp, in: p)
        return CommandResult("\(now.count == 1 ? "Moved" : "Moved \(now.count) clips:") \(now.prefix(20).map { "\($0.name) to \($0.span) \($0.lanes)" }.joined(separator: ", "))\(now.count > 20 ? "…" : "")\(Edits.with(along)).\(stayed.isEmpty ? "" : " \(Finder.some(stayed.compactMap(c.clip), 6)) stayed where \(stayed.count == 1 ? "it was" : "they were").")\(length(old, c, p))", data: data(ids))
    }

    /// Clips of the main lane exchange the places they have there, until they stand in this order.
    private static func arrange(_ ids: [ID], _ comp: ID, in p: inout Project) {
        guard let c = p.comp(comp) else { return }
        var next = ids.makeIterator()
        for (i, id) in Timeline.lane(0, of: c).map({ k in ids.contains(k.id) ? next.next() ?? k.id : k.id }).enumerated() {
            guard let c = p.comp(comp), case let now = Timeline.lane(0, of: c), i < now.count, now[i].id != id else { continue }
            Timeline.move(Set([id]).union(Edits.partners([id], c)), nextTo: now[i].id, after: false, comp: c.id, in: &p)
        }
    }

    /// The clips of the main lane in another order: "order": ["c6", "c2", "c4"], or a list of them without a place. nil when that isn't what was asked for.
    private static func reorder(_ call: Call, _ order: JSON?) throws -> CommandResult? {
        let places = ["to", "by", "after", "before", "lane"].filter(call.has), clip = call["clip"], said = order ?? clip ?? .null, u = Call.unpacked(said)
        // ("index": 0 beside a list is a place that nobody here knows.)
        if order == nil, call.rest.keys.contains(where: { !Set(Op.words($0)).isDisjoint(with: ["index", "position", "place", "slot"]) }) { return nil }
        guard order != nil || places.isEmpty || places == ["to"] && Read.number(call["to"] ?? .null)?.value == 0, (u.array?.count ?? 0) > 1 || u.text?.contains(",") ?? false else { return nil }
        let r: (row: [Clip], comp: Comp, p: Project)? = try call.edit { p in
            let f = try call.finder(p), named = try f.clips(said), row = Timeline.lane(0, of: f.comp), ids = named.map(\.id)
            guard f.comp.magnetic, named.allSatisfy({ $0.lane == 0 }) else {
                if order == nil { return (nil, "Move") }
                throw CommandError("Only the clips of the main lane have an order. Those on other lanes can start at any time: \(Show.call("move", ["clip": .string(named.first { $0.lane != 0 }?.id ?? ids[0]), "to": "<seconds>"])).")
            }
            // (With "to": 0 a few of them only go to the front.)
            if order == nil, !places.isEmpty, ids.count < row.count { return (nil, "Move") }
            arrange(ids, f.comp.id, in: &p)
            guard let c = p.comp(f.comp.id) else { return (nil, "Move") }
            // What is locked can be in the list, but it keeps its place.
            let shut = zip(row, Timeline.lane(0, of: c)).filter { $0.id != $1.id && ($0.locked || f.comp.lane(0).locked) }.map(\.0)
            if !shut.isEmpty { _ = try f.unlocked(shut) }
            return ((Timeline.lane(0, of: c), f.comp, p), "Put clips in another order")
        }
        guard let r else { return nil }
        let same = r.row.map(\.id) == Timeline.lane(0, of: r.comp).map(\.id)
        Edits.tellMoved(r.comp, r.p.comp(r.comp.id), but: Set(r.row.map(\.id)), call)
        return CommandResult("\(same ? "Nothing moved: the main lane plays in this order already" : "The main lane plays in this order now"): \(r.row.prefix(20).map { "\($0.label) \(Show.span($0))" }.joined(separator: ", "))\(r.row.count > 20 ? "…" : "").", data: data(r.row.map(\.id)))
    }

    static func delete(_ call: Call) throws -> CommandResult {
        // What is gone already is no mistake.
        if try call.project().comps.allSatisfy(\.clips.isEmpty) { call.op.args.forEach { _ = call[$0.name] }; _ = call.takeRest(); return CommandResult("Nothing to delete: the timeline is empty.") }
        if let w = call["clip"]?.text, case let f = try call.finder(call.project()) {
            if let none = f.none(w) { _ = call.takeRest(Stretch.isEnd); return CommandResult("Nothing to delete. \(none) \(f.roster())") }
            if let m = f.idle(w) { return CommandResult("Nothing to delete: \(m.label) is a file of the project, and no clip shows it. \(f.roster())") }
        }
        let behind = try part(call)
        // (One end, or a moment, and a length are one, too.)
        let long = Stretch.long(call.rest), part = long ?? Stretch(call.rest.filter { Stretch.isEnd($0.key) }) ?? behind?.times
        _ = call.takeRest { long?.names.contains($0) ?? false || Stretch.isEnd($0) }
        // "all" with "type": "text", "texts" with "text": "Good night": what is said beside “clip” says what exactly goes.
        // "keep": "audio" beside a video is about the sound in it.
        func isSound(_ s: String) -> Bool { let w = Set(Op.words(s)); return !w.isDisjoint(with: ["audio", "sound"]) && w.isSubset(of: ["audio", "sound", "keep", "the", "its", "their", "own", "original"]) }
        let hears = call["except"]?.text.map(isSound) ?? call.rest.contains { isSound($0.key) && Op.words($0.key).contains("keep") && $0.value.flag == true }
        let isAll = call["clip"].map(isAll) ?? false, marks = call.takeRest { Editing.marks.contains(Easing.key($0)) || !isAll && ["at", "time"].contains(Easing.key($0)) }
        var stayed: [String] = [], anew: [ID] = [], kept: Set<ID> = []
        let (named, before, p): ([Clip], Comp, Project) = try call.edit { p in
            // (A name that several clips have can mean only one of them.)
            let f = try call.finder(p)
            func heard(_ l: [Clip]) throws {
                let loud = l.filter { $0.kind == .video && !$0.muted && p.item($0.media)?.hasAudio ?? false }
                if loud.isEmpty { return }
                let gone = Show.call("delete_clips", ["clip": .string(l.filter { $0.kind != .audio }.map(\.id).joined(separator: ", "))])
                throw CommandError("Nothing was deleted: the sound of \(Finder.some(loud)) is in the \(loud.count == 1 ? "video itself and would go with it" : "videos themselves and would go with them"). To keep it: \(Show.call("detach_audio", ["clip": .string(loud.map(\.id).joined(separator: ", "))])), then \(gone). To delete it as well: \(gone).")
            }
            if hears, !f.comp.clips.contains(where: { $0.kind == .audio }), let k = call["clip"], let l = try? f.clips(k) { try heard(l) }
            let all = try behind.map { try f.unlocked(f.clips(.string($0.clip))) } ?? f.editable(strict: marks.isEmpty && part == nil)
            (stayed, kept) = ([], f.spared)
            let named = try marks.reduce(all) { try fitting($0, $1, f, call, &stayed) }
            if let part { try whole(named, part, f, call) }
            if hears, f.omitted.isEmpty { try heard(named) }
            let c = f.comp, ids = Set(try f.unlocked(Titles.gone(named, c)).map(\.id)), clips = c.clips.filter { ids.contains($0.id) }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }, ripple = try call.flag("ripple")
            let users = c.clips.filter { k in !ids.contains(k.id) && (c.clip(k.parent).map { ids.contains($0.id) && !Carrier.isOne($0) } ?? false || k.matte.map { ids.contains($0.clip) } ?? false) }
            if !users.isEmpty { call.warn("\(Finder.some(users)) followed or showed through what was deleted, and stand\(users.count == 1 ? "s" : "") alone now.") }
            // The sound of a picture that went is left over. A picture is mostly wanted without its sound, too.
            func linked(_ k: Clip, _ kind: (Clip) -> Bool) -> Bool { clips.contains { $0.link == k.link && kind($0) } }
            let left = c.clips.filter { k in !ids.contains(k.id) && !f.spared.contains(k.id) && k.link != nil && Titles.parts(k.id, c).isEmpty && linked(k) { _ in true } }
            let over = left.filter { k in k.kind == .audio && !k.locked && linked(k, \.kind.isVisual) }, mute = left.filter { k in k.kind == .video && k.muted && linked(k) { $0.kind == .audio } }, more = left.filter { k in !(over + mute).contains { $0.id == k.id } }
            if !over.isEmpty { call.warn("\(Finder.some(over)) \(over.count == 1 ? "is the sound" : "are the sounds") of what was deleted, and still there. To take \(over.count == 1 ? "it" : "them") away as well: \(Show.call("delete_clips", ["clip": .string(over.map(\.id).joined(separator: ", "))])).") }
            if !mute.isEmpty { call.warn("\(Finder.some(mute)) \(mute.count == 1 ? "has" : "have") no sound now.") }
            if !more.isEmpty { call.warn("\(Finder.some(more)) \(more.count == 1 ? "was" : "were") linked to what was deleted and \(more.count == 1 ? "is" : "are") still there.") }
            let shapes = c.clips.filter { m in !ids.contains(m.id) && clips.contains { $0.matte?.clip == m.id } && !c.clips.contains { $0.matte?.clip == m.id && !ids.contains($0.id) } }
            if !shapes.isEmpty { call.warn("\(Finder.some(shapes)) only gave \(shapes.count == 1 ? "its" : "their") shape to what was deleted and can be seen now. Delete \(shapes.count == 1 ? "it" : "them") too if nothing else needs \(shapes.count == 1 ? "it" : "them").") }
            let e = Evaluator(project: p, comp: c), was = p
            _ = p.edit(c.id) { $0.part(from: ids, e) }
            if ripple == false { Timeline.lift(ids, comp: c.id, in: &p) } else { Timeline.remove(ids, ripple: ripple ?? false, comp: c.id, in: &p) }
            // What is left of a title makes no room any more for the line that is gone.
            anew = TitleUse.follow(from: was, to: &p, timed: false)
            return ((named, c, p), clips.count == 1 ? "Delete “\(clips[0].name)”" : "Delete \(clips.count) clips")
        }
        stayed.forEach(call.warn)
        call.engine.dropped(named.compactMap(\.media), of: p.id)
        // What went with them counts, too.
        let c = (call.edited ?? p).comp(before.id), left = Set(c?.clips.map(\.id) ?? []), old = before.duration
        let gone = before.clips.filter { !left.contains($0.id) }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        for t in Titles.all(before) where named.contains(where: { k in t.contains { $0.id == k.id } }) {
            let rest = t.filter { left.contains($0.id) }
            if rest.isEmpty {
                // Who names a shape of it may have meant only that.
                let own = named.filter { k in t.contains { $0.id == k.id } }
                if let k = own.first, own.count == 1, t.count > 1, k.id != Titles.main(t)?.id { call.warn("\(k.label) was a part of that title, so all of it is gone.\(call.otherwise("If only \(k.id) was meant", Show.call("set", ["clip": .string(k.id), "set": ["enabled": false]])))") }
                continue
            }
            let still = t.contains { Carrier.isOne($0) && !left.contains($0.id) }
            call.warn(still ? "The title \(Titles.ids(rest)) is still there and no longer moves as a whole." : "The rest of that title stays\(rest.contains { anew.contains($0.id) } ? ", laid out anew" : ""): \(Finder.some(rest)). To take out all of it name \(rest[0].id), too.")
        }
        // Who deletes a picture easily forgets what lies over it, unless it was to stay. (In a batch the next step may take that out.)
        let over = call.draft != nil ? [] : before.clips.filter { k in !kept.contains(k.id) && [.text, .shape, .video, .image, .solid, .comp].contains(k.kind) && k.lane > 0 && c?.clip(k.id)?.start == k.start && gone.contains { $0.lane == 0 && ($0.link == nil || $0.link != k.link) && min($0.end, k.end) - max($0.start, k.start) > k.duration * 0.5 } }
        if case let names = Titles.grouped(over, before).map(\.name), !names.isEmpty { call.warn("\(Show.big(names.count > 4 ? "\(names.prefix(4).joined(separator: ", ")) and \(names.count - 4) more" : Read.list(names))) lay over what was deleted and \(names.count == 1 ? "is" : "are") still there.") }
        Edits.tellMoved(before, c, call)
        let empty = c?.clips.isEmpty ?? true, row = c.map { Timeline.lane(0, of: $0) } ?? [], bare = !empty && gone.contains { $0.lane == 0 } && row.allSatisfy(Timeline.isGap)
        // (What goes on after the last picture is told with its call.)
        let hole = !empty && !bare && gone.contains { k in k.lane == 0 && k.start < (row.map(\.end).max() ?? 0) && !row.contains { $0.contains(k.start) && !Timeline.isGap($0) } }
        let names = Titles.grouped(gone, before).map(\.name), within = before.id == p.main ? "" : " in “\(before.name)”"
        return CommandResult("Deleted \(names.count > 14 ? "\(names.prefix(13).joined(separator: ", ")) and \(names.count - 13) more" : Read.list(names)).\(empty ? " \(called(before, p)) is empty now; undo brings it all back." : length(old, c, p) + (bare ? " The main lane\(within) is empty now." : hole ? " The main lane\(within) shows nothing there now." : ""))", data: ["deleted": .list(gone.map(\.id)), "duration": .number((c?.duration ?? 0).tidy)])
    }

    /// Those among clips that something else fits, too: a kind, a name, a lane, a moment.
    private static func fitting(_ list: [Clip], _ mark: (name: String, value: JSON), _ f: Finder, _ call: Call, _ stayed: inout [String]) throws -> [Clip] {
        let w = mark.value.text ?? "", isLane = ["lane", "layer", "track"].contains(Easing.key(mark.name)) && Int(w) != nil
        let told = call.warnings, now = ["at", "time"].contains(Easing.key(mark.name)) ? try f.time(mark.value, mark.name) : nil
        let hits = Set(Titles.whole(try now.map { t in f.comp.clips.filter { $0.contains(t) } } ?? f.clips(isLane ? .string("lane \(w)") : mark.value), f.comp).map(\.id)), left = list.filter { hits.contains($0.id) }
        call.hush(to: told)
        // (What it fits can be locked, and then it isn't among them.)
        if left.isEmpty, case let shut = f.comp.clips.filter({ hits.contains($0.id) }), !shut.isEmpty, shut.allSatisfy(f.comp.isLocked) { _ = try f.unlocked(shut) }
        guard !left.isEmpty else { throw CommandError("Nothing was deleted: “\(mark.name)” \(Read.quoted(mark.value)) doesn't fit \(Finder.some(list))\(hits.isEmpty ? "" : ", only \(Finder.some(f.comp.clips.filter { hits.contains($0.id) }))"). Name what is to go in “clip” alone.") }
        if left.count < list.count {
            let names = Titles.grouped(list.filter { !hits.contains($0.id) }, f.comp).map(\.name)
            stayed.append("Only what fits “\(mark.name)” \(Read.quoted(mark.value)) was deleted. \(names.count > 8 ? "\(names.prefix(7).joined(separator: ", ")) and \(names.count - 7) more" : Read.list(names)) stayed.")
        }
        return left
    }

    /// A stretch beside clips in seconds of the timeline. Of the one clip there is they can be counted from its start.
    static func times(_ part: Stretch, _ start: Double, _ end: Double, isOne: Bool, _ f: Finder) throws -> (from: Double, to: Double) {
        let e = f.comp.frame, from = try part.from.map { try f.time($0, "from") } ?? start, to = try part.to.map { try f.time($0, "to") } ?? end
        let isOwn = part.to == nil ? from > e && from < min(start, end - start) - e : (to <= start + e || part.from != nil && from >= end - e) && to <= end - start + e
        return isOne && isOwn ? (part.from == nil ? from : from + start, part.to == nil ? to : to + start) : (from, to)
    }

    /// The call that does something to a part of some clips only: they are cut where it begins and ends, and then it is done to what lies between. What that is
    /// called only the cut tells, so the steps have a name for it, which holds among those of another batch, too.
    static func piece(_ clips: [Clip], _ from: Double, _ to: Double, _ step: [String: JSON], _ call: Call, _ e: Double) -> String {
        var cuts: [(at: [String], clips: [ID])] = [], who: [String] = [], steps: [JSON] = []
        for k in clips {
            let at = [from, to].filter { $0 > k.start + e && $0 < k.end - e }.map(\.tidy.short)
            if at.isEmpty { who.append(k.id) } else if let i = cuts.firstIndex(where: { $0.at == at }) { cuts[i].clips.append(k.id) } else { cuts.append((at, [k.id])) }
        }
        for (i, x) in cuts.enumerated() {
            let name = cuts.count == 1 ? "part" : "part\(i + 1)", isLate = x.at[0] == from.tidy.short
            steps.append(["op": "split", "clip": .string(x.clips.joined(separator: ", ")), "at": .string(x.at.joined(separator: ", ")), "as": .string(name)])
            // (What comes first keeps the id.)
            who += x.clips.indices.map { n in !isLate ? x.clips[n] : x.clips.count == 1 ? "$\(name).clip" : "$\(name).clips.\(n * (x.at.count + 1) + 1)" }
        }
        let last = step.merging(["clip": .string(who.joined(separator: ", "))]) { $1 }, whose: [String: JSON] = call.ref.map { ["project": .string($0)] } ?? [:]
        if steps.isEmpty { return Show.call(step["op"]?.text ?? "set", .object(last.filter { $0.key != "op" }.merging(whose) { $1 })) }
        steps.append(.object(last))
        // (No batch goes into another one.)
        return call.draft != nil ? "in place of this step \(steps.map(Show.spaced).joined(separator: ", "))" : Show.call("batch", .object(whose.merging(["ops": .array(steps)]) { $1 }))
    }

    /// Clips can only be deleted whole. Who names a stretch of time beside them wants less than that, unless they lie in it.
    private static func whole(_ named: [Clip], _ part: Stretch, _ f: Finder, _ call: Call) throws {
        guard let start = named.map(\.start).min(), let end = named.map(\.end).max() else { return }
        let e = f.comp.frame, (from, to) = try times(part, start, end, isOne: named.count == 1, f)
        let inside = named.filter { $0.start > from - e && $0.end < to + e }
        if inside.count == named.count { return }
        guard to > from else {
            // (One end alone can lie beyond the clip.)
            let isBoth = part.from != nil && part.to != nil, it = named.count == 1 ? "it" : "them"
            throw CommandError("\(isBoth ? "“to” has to be after “from”." : "\(named.count == 1 ? "\(named[0].label) runs" : "These clips run") from \(Show.time(start)) to \(Show.time(end)), so nothing of \(it) is \(part.to == nil ? "after \(Show.time(from))" : "before \(Show.time(to))").") To delete all of \(it): \(Show.call("delete_clips", ["clip": .string(named.map(\.id).joined(separator: ", "))])).")
        }
        let main = named.allSatisfy { $0.lane == 0 && $0.kind != .audio }, ids = named.map(\.id).joined(separator: ", "), cuts = [from, to].filter { $0 > start + e && $0 < end - e }.map(\.tidy.short), hit = named.filter { $0.start < to - e && $0.end > from + e }
        // (For clips of the main lane all lanes are cut. With words or music the picture would go as well.)
        let piece = !main && named.count > 1 ? hit.count == inside.count ? "" : " To take only \(Show.span(from, to)) out of them: \(Editing.piece(hit, from, to, ["op": "delete_clips"], call, e))."
            : main ? " To take only \(Show.span(from, to)) out of \(f.whole()): \(f.offer("delete_range", ["from": .number(from.tidy), "to": .number(to.tidy), "keep": call["except"] ?? .null]))."
            : cuts.isEmpty ? " Nothing of it is in \(Show.span(from, to))." : " To take only \(Show.span(from, to)) out of it: \(Show.call("split", ["clip": .string(ids), "at": .string(cuts.joined(separator: ", "))])), then delete_clips with that part."
        let some = inside.isEmpty ? "" : " Only \(Finder.some(inside, 6)) \(inside.count == 1 ? "lies" : "lie") in that time: \(Show.call("delete_clips", ["clip": .string(inside.map(\.id).joined(separator: ", "))]))."
        throw CommandError("delete_clips takes whole clips, and \(named.count == 1 ? "\(named[0].label) runs from \(Show.time(start)) to \(Show.time(end))" : "\(named.contains { $0.start < to - e && $0.end > from + e } ? "not all" : "none") of these \(named.contains { $0.start < to - e && $0.end > from + e } ? "are" : "is") in \(Show.span(from, to))").\(piece)\(some) To delete all of \(named.count == 1 ? named[0].id : "them"): \(Show.call("delete_clips", ["clip": .string(ids)])).")
    }

    /// A stretch with a clip beside it. Its seconds are meant where it doesn't run at that time of the video; and as all lanes are cut, a clip of
    /// another lane can't be.
    private static func stretch(of j: JSON, _ a: Double, _ b: Double, _ f: Finder, _ call: Call) throws -> (from: Double, to: Double) {
        if isAll(j) { return (a, b) }
        let k = try f.clip(j), e = f.comp.frame / 2, inside = a > k.start - e && b < k.end + e, from = inside ? a : a + k.start, to = inside ? b : b + k.start
        guard inside || b < k.duration + e else { throw CommandError("\(k.label) runs from \(Show.time(k.start)) to \(Show.time(k.end)), and \(Show.span(a, b)) isn't all in it. For that part of \(f.whole()), whatever clips are there: \(f.offer("delete_range", ["from": .number(a.tidy), "to": .number(b.tidy)])).") }
        // (At its own start and end there is nothing to cut.)
        let cuts = [from, to].filter { $0 > k.start + e && $0 < k.end - e }.map(\.tidy.short)
        guard k.lane == 0 else {
            throw CommandError("delete_range cuts all lanes. " + (cuts.isEmpty ? "\(k.label) is all in \(Show.span(from, to)). To delete it alone: \(Show.call("delete_clips", ["clip": .string(k.id)]))."
                : "To take \(Show.span(from, to)) out of \(k.label) alone: \(Show.call("split", ["clip": .string(k.id), "at": .string(cuts.joined(separator: ", "))])), then delete_clips with that part."))
        }
        if !inside { call.warn("\(k.id) runs from \(Show.time(k.start)) to \(Show.time(k.end)), so \(Show.span(a, b)) was counted from its start.") }
        return (from, to)
    }

    /// What “keep” names, with what belongs to it, as far as it reaches into the stretch. A clip of the main lane doesn't stay whole for its sound: then the
    /// stretch would still be there.
    private static func spared(_ named: Set<ID>, _ a: Double, _ b: Double, _ f: Finder, _ call: Call) throws -> Set<ID> {
        let c = f.comp, keep = Timeline.kept(named, a, b, in: c), e = c.frame / 2
        func isIn(_ k: Clip) -> Bool { k.start < b - e && k.end > a + e }
        // (A title is one thing, whichever of its clips is named.)
        let more = c.clips.filter { keep.contains($0.id) && !named.contains($0.id) && isIn($0) && Titles.parts($0.id, c).isEmpty }
        let pairs = more.filter { $0.lane == 0 }.compactMap { m -> (main: Clip, own: Clip, all: Set<ID>)? in
            let all = Timeline.together([m.id], in: c)
            return c.clips.first { all.contains($0.id) && named.contains($0.id) }.map { (m, $0, all) }
        }
        guard !pairs.isEmpty else { return keep }
        let both = pairs.reduce(into: Set<ID>()) { $0.formUnion($1.all) }, own = c.clips.filter { k in pairs.contains { $0.own.id == k.id } }, one = own.count == 1
        let rest = c.clips.filter { named.contains($0.id) && !both.contains($0.id) && isIn($0) }.map(\.id)
        var again: [String: JSON] = ["from": .number(a.tidy), "to": .number(b.tidy)]
        if !rest.isEmpty { again["keep"] = .string(rest.joined(separator: ", ")) }
        // (What is locked can't be cut before it is unlocked.)
        let shut = c.clips.filter { both.contains($0.id) && isIn($0) && c.isLocked($0) }, open = shut.isEmpty ? "" : "\(f.unlock(shut)), then "
        let alone = own.contains(where: c.isLocked) || pairs.contains { $0.own.link == nil || $0.own.link != $0.main.link } ? ""
            : " To let \(Read.list(own.map(\.id))) go on by \(one ? "itself" : "themselves"): \(Show.call("set", ["clip": .string(own.map(\.id).joined(separator: ", ")), "set": ["link": "none"]])), then this call again."
        throw CommandError("\(Finder.some(own)) \(one ? "belongs" : "belong") to \(Finder.some(pairs.map(\.main))) on the main lane, which would be cut there, so \(one ? "it" : "they") can't stay whole. To cut \(own.count + pairs.count == 2 ? "both" : "all of them"): \(open)\(f.offer("delete_range", again)).\(alone)")
    }

    /// What a cut can mean that lacks its start or its end. (An example with times that nobody named is sent as it stands, and deletes something.)
    static func ways(_ call: Call, of clip: JSON?) -> String {
        let f = try? call.finder(call.project()), a = (try? f?.moment("from")).flatMap { $0 }, b = (try? f?.moment("to")).flatMap { $0 }, end = f?.comp.duration ?? 0, e = (f?.comp.frame ?? 0) / 2
        if f?.comp.clips.isEmpty == true { return "There are no clips yet, so there is nothing to take out." }
        // (What can't be read, or isn't there, isn't offered once more.)
        let isKept = call["keep"] == nil || (try? f?.kept()).flatMap { $0 } != nil
        var out: [String] = [], part: [String: JSON] = ["from": a == nil ? "<start>" : call["from"] ?? .null, "to": b == nil ? "<end>" : call["to"] ?? .null]
        if !isKept { part["keep"] = "<clips>" }
        if let clip, !isAll(clip), let f {
            part["clip"] = (try? f.clip(clip)).map { .string($0.id) } ?? "<clip>"
            if call["from"] == nil, call["to"] == nil, let k = try? f.clip(clip) { out.append("To delete all of \(k.label): \(Show.call("delete_clips", ["clip": .string(k.id)])).") }
        } else if isKept, let t = a ?? b, t > e, t < end - e {
            out.append(a != nil ? "To take out all from \(Show.time(t)) on: \(call.again(["to": "end"]))." : "To take out all before \(Show.time(t)): \(call.again(["from": 0])).")
        }
        return (out + ["To take out a part: \(call.again(part))."]).joined(separator: " ")
    }

    static func deleteRange(_ call: Call) throws -> CommandResult {
        var gone: [String] = [], again: String?, first: TransitionWindow?, stays: [Clip] = [], held: [Clip] = [], kept: [ID] = [], spare: [Clip] = [], soft: [String] = [], cuts: [(from: Double, to: Double)] = []
        let own = call.takeRest { Arg.clips.answers(to: Easing.key($0)) }.first?.value
        // "fadeOut": 2 beside a new end of the video is for the music that ends there.
        let fades = call.takeRest { ["fadeout", "fade"].contains(Easing.key($0)) }.map { (name: "fadeOut", value: $0.value) }
        let (a, b, old, p): (Double, Double, Comp, Project) = try call.edit { p in
            let f = own == nil ? try call.finder(p).here() : try call.finder(p), named = try f.kept(), was = p
            guard var a = try f.moment("from"), var b = try f.moment("to") else { throw CommandError("Say “from” and “to”.") }
            if let own, b > a { (a, b) = try stretch(of: own, a, b, f, call) }
            guard a < f.comp.duration - f.comp.frame * 0.51 else {
                if f.comp.clips.isEmpty { throw CommandError("There is nothing to take out. \(f.roster())") }
                // ("from": "end", "to": 2 are its last two seconds.)
                var tip = ""
                if call["from"]?.text?.trimmingCharacters(in: .whitespaces).lowercased() == "end" {
                    tip = b > 0 && b < f.comp.duration / 2 ? " Its last \(Show.seconds(b)) are \(f.offer("delete_range", ["from": .string("end-\(b.short)"), "to": "end"]))." : " Its last seconds begin at \"end-<seconds>\"."
                }
                throw CommandError("\(Show.big(f.whole())) ends at \(Show.time(f.comp.duration)), so there is nothing to take out after \(Show.time(a)).\(tip)")
            }
            // ("from": "end-2", "to": 12 can only be about the end of the video.)
            if b < a, call["from"]?.text?.lowercased().hasPrefix("end") ?? false { throw CommandError("“to” is before “from”, which is at \(Show.time(a)).\(b > f.comp.frame ? " To let \(f.whole()) end at \(Show.time(b)): \(f.offer("delete_range", ["from": .number(b.tidy), "to": "end"]))." : "") To take its last \(Show.seconds(f.comp.duration - a)) off: \(f.offer("delete_range", ["from": .number(a.tidy), "to": "end"])).") }
            guard b > a else { throw CommandError("“to” has to be after “from”.\(a > b ? " \(f.offer("delete_range", ["from": .number(b.tidy), "to": .number(a.tidy)]))" : "")") }
            let end = min(b, f.comp.duration), keep = try spared(named, a, end, f, call)
            cuts = Timeline.free(keep, a, end, in: f.comp)
            if cuts.isEmpty, keep.isEmpty { throw CommandError("From \(Show.time(a)) to \(Show.time(end)) is less than a frame, so there is nothing to take out.") }
            let locked = f.comp.clips.filter { k in f.comp.isLocked(k) && !keep.contains(k.id) && cuts.contains { k.start < $0.to && k.end > $0.from } }
            if !locked.isEmpty {
                let one = locked.count == 1, stay = (named.sorted { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) } + locked.map(\.id)).joined(separator: ", ")
                // (Not where nothing would be left to take out.)
                let isWay = (try? spared(named.union(locked.map(\.id)), a, end, f, call)).map { !Timeline.free($0, a, end, in: f.comp).isEmpty } ?? false
                throw CommandError("\(Finder.some(locked)) \(one ? "is" : "are") locked and in that stretch. \(isWay ? "To cut around \(one ? "it" : "them"): \(f.offer("delete_range", ["from": .number(a.tidy), "to": .number(end.tidy), "keep": .string(stay)])). Or unlock" : "Unlock") \(one ? "it" : "them"): \(f.unlock(locked)).")
            }
            Timeline.deleteRange(a, end, keep: keep, comp: f.comp.id, in: &p)
            let had = Timeline.transitions(f.comp)
            Structure.mend(had, f.comp.id, in: &p)
            // (A clip keeps the transition it comes with: then that is at the new cut, and the last piece of a clip has the one it goes with.)
            let has = p.comp(f.comp.id).map { Timeline.transitions($0) } ?? []
            for w in has where w.from == nil && had.contains(where: { $0.to == w.to && $0.from != nil }) { first = w }
            for w in had where !has.contains(where: { n in w.to != nil ? n.to == w.to : n.to == nil && (n.from == w.from || !f.comp.clips.contains { $0.id == n.from }) }) {
                if let l = w.from, let r = w.to { gone.append("the transition between \(l) and \(r)"); continue }
                gone.append("the \(Show.dip(w.transition).map { "fade \(w.to == nil ? "to" : "from") \($0)" } ?? "transition") at the \(w.to == nil ? "end" : "start") of \(w.from ?? w.to ?? "it")")
                // (The end of the video is another one now, and it was to go like that.)
                if w.to == nil, let l = f.comp.clip(w.from), l.lane == 0, abs(l.end - f.comp.duration) < f.comp.frame { again = Show.call("add_transition", f.comp.id == p.main ? ["transition": .string(Show.dip(w.transition).map { "fade to \($0)" } ?? w.transition.type), "at": "end", "duration": .number(w.transition.duration.tidy)] : ["transition": .string(w.transition.type), "at": "end", "duration": .number(w.transition.duration.tidy), "comp": .string(f.comp.id)]) }
            }
            held = f.comp.clips.filter { $0.lane == 0 && keep.contains($0.id) && $0.start < end && $0.end > a }
            kept = keep.intersection(named).sorted { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) }
            spare = f.comp.clips.filter { keep.contains($0.id) && $0.start < end - f.comp.frame / 2 && $0.end > a + f.comp.frame / 2 }
            // What is in “keep” was all there is, and "Took out 40 s" read like done.
            if p.comp(f.comp.id)?.clips == f.comp.clips { (stays, gone, again, p) = (f.comp.clips.filter { keep.contains($0.id) && $0.start < end && $0.end > a }, [], nil, was) }
            guard let new = p.comp(f.comp.id), !new.clips.isEmpty else { throw CommandError("\(Show.span(a, end)) is all there is, so nothing would be left of \(f.whole()). To make it shorter say where it ends: \(f.offer("trim", ["end": "<seconds>"])). To empty \(f.whole("the timeline")): \(f.offer("delete_clips", ["clip": "all"])).") }
            if !fades.isEmpty {
                let stop = end - cuts.reduce(0) { $0 + $1.to - $1.from }
                let last = cuts.last.map { $0.to > f.comp.duration - f.comp.frame } ?? false ? new.clips.filter { k in k.kind == .audio && abs(k.end - stop) < new.frame && f.comp.clip(k.id).map { $0.end > k.end + new.frame / 2 } ?? true } : []
                soft = last.isEmpty ? [] : try Setter(call: call, comp: new.id).apply(fades, to: last.map(\.id), lenient: true, in: &p).map { x in "\(new.clip(x.clip)?.label ?? x.clip): \(x.changes.joined(separator: ", "))" }
                if last.isEmpty { call.warn("No sound was cut off at the end of \(f.whole()), so “fadeOut” had nothing to do. For the picture: \(f.offer("add_transition", ["transition": "fade to black", "at": "end"])).") }
            }
            return ((a, end, f.comp, p), "Cut out \(Show.span(a, end))")
        }
        if !stays.isEmpty {
            let shut = stays.filter(old.isLocked), open = shut.isEmpty ? "" : (try? call.finder(p)).map { "\($0.unlock(shut)), then " } ?? ""
            // (On the main lane its time stays, whatever lies over it.)
            let row = old.magnetic ? stays.filter { $0.lane == 0 } : []
            if !row.isEmpty, old.clips.contains(where: { k in k.start < b && k.end > a && !stays.contains { $0.id == k.id } }) {
                return CommandResult("Nothing was taken out: from \(Show.time(a)) to \(Show.time(b)) \(Finder.some(row)) \(row.count == 1 ? "is" : "are") on the main lane, and “keep” says that \(row.count == 1 ? "it stays" : "they stay"). To take the stretch out: \(open)the same without “keep”.", data: data(row.map(\.id)))
            }
            let whole = stays.filter { $0.kind != .audio && !old.isLocked($0) }, way = whole.isEmpty ? "" : " To delete \(whole.count == 1 ? whole[0].id : "clips"): \(Show.call("delete_clips", ["clip": .string(whole.map(\.id).joined(separator: ", "))]))."
            return CommandResult("Nothing was taken out: from \(Show.time(a)) to \(Show.time(b)) there is only \(Finder.some(stays)), and “keep” says that \(stays.count == 1 ? "it stays" : "they stay").\(way) To take the stretch out: \(open)the same without “keep”.", data: data(stays.map(\.id)))
        }
        // (Between two clips it was a change from one to the other. Now it fades in from nothing.)
        if let w = first, let id = w.to, stays.isEmpty { call.warn("\(id) keeps its \(EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type), so it comes in from nothing with that now. For a plain start: \(Show.call("remove_transition", old.id == p.main ? ["clip": .string(id)] : ["clip": .string(id), "comp": .string(old.id)])).") }
        if !gone.isEmpty { call.warn("\(Show.big(Read.list(gone))) went with it.\(again.map { " To let what is last now end like that: \($0)." } ?? "")") }
        let c = (call.edited ?? p).comp(old.id) ?? old, lost = old.clips.filter { c.clip($0.id) == nil }
        // (Sound that begins before its picture has no room at the start of the video, when both move up.)
        let short = spare.filter { k in c.clip(k.id).map { $0.duration < k.duration - c.frame / 2 } ?? false }
        let along = spare.filter { k in !kept.contains(k.id) && !short.contains { $0.id == k.id } && Titles.parts(k.id, old).isEmpty }
        if !along.isEmpty { call.onceDone("\(Finder.some(along)) \(along.count == 1 ? "belongs" : "belong") to what “keep” names and stayed whole, too.") }
        for k in short { call.warn("\(k.label) couldn't stay whole: it is \(Show.seconds(c.clip(k.id)?.duration ?? 0)) long now instead of \(Show.seconds(k.duration)).") }
        call.engine.dropped(lost.compactMap(\.media), of: p.id)
        let x = held.isEmpty ? a : cuts.first?.from ?? a, y = held.isEmpty ? b : cuts.last?.to ?? b, next = Timeline.lane(0, of: c).filter { $0.start > x - c.frame / 2 }
        var said = "Took out \(Show.span(a, b)) (\(Show.seconds(b - a)))."
        if !held.isEmpty { said = "Took out \(Read.list(cuts.map { Show.span($0.from, $0.to) })) (\(Show.seconds(cuts.reduce(0) { $0 + $1.to - $1.from }))). \(Finder.some(held)) stayed whole, so the rest of \(Show.span(a, b)) is still there." }
        if !lost.isEmpty, case let l = Titles.some(lost, old, 6) { said += " \(Show.big(l.text)) \(l.count == 1 ? "was" : "were") all in there, so \(l.count == 1 ? "it is" : "they are") gone." }
        // (The end of a clip that was cut in two is a new clip.)
        let parts = c.clips.filter { k in old.clip(k.id) == nil && !next.prefix(4).contains { $0.id == k.id } }
        if !parts.isEmpty { said += " New, because it was cut in two: \(Titles.some(parts, c, 6).text)." }
        if !next.isEmpty { said += " After the cut: \(next.prefix(4).map { "\($0.label)\(old.clip($0.id) == nil ? " (new)" : "") \(Show.span($0))" }.joined(separator: ", "))\(next.count > 4 ? "…" : "")." }
        let main = Timeline.lane(0, of: old), whole = lost.filter { $0.lane == 0 && !Timeline.isGap($0) }
        // Music that lost a piece: its end, or a jump in the middle of it. Six of twenty-four seconds were left, and nothing said so.
        for k in old.clips where k.kind == .audio && p.item(k.media)?.isMusic ?? false {
            guard let n = c.clip(k.id), n.end < k.end - c.frame, k.end > x + c.frame, k.start < x - c.frame else { continue }
            let jumps = parts.contains { $0.media == k.media } || k.end > y + c.frame, exact = !whole.isEmpty && abs((whole.map(\.start).min() ?? 0) - a) < 0.1 && abs((whole.map(\.end).max() ?? 0) - b) < 0.1
            // (Where it plays alone there would be nothing to take out with it in “keep”, and a picture that it belongs to can't be cut without it.)
            let own = Timeline.together([k.id], in: old), alone = !old.clips.contains { $0.end > a + c.frame / 2 && !own.contains($0.id) && !kept.contains($0.id) }
            let tied = old.clips.contains { own.contains($0.id) && $0.lane == 0 && $0.start < b - c.frame / 2 && $0.end > a + c.frame / 2 }
            let way = jumps ? alone || tied ? "" : call.otherwise("To keep it whole", Finder.offer("delete_range", ["from": .number(a.tidy), "to": .number(b.tidy), "keep": .string((kept + [k.id]).joined(separator: ", "))], c, p))
                : exact ? call.otherwise("If only \(Finder.some(whole, 4)) \(whole.count == 1 ? "was" : "were") to go", Show.call("delete_clips", ["clip": .string(whole.map(\.id).joined(separator: ", "))])) : ""
            // (Around a clip that stayed it is cut on both sides.)
            let places = cuts.indices.map { i in cuts[i].from - cuts[..<i].reduce(0) { $0 + $1.to - $1.from } }.filter { $0 > k.start + c.frame / 2 }
            call.warn("\(k.label) \(jumps ? "\(alone ? "" : "was cut as well and ")jumps at \(Read.list(places.map(Show.time)))\(alone ? " now" : "")" : "ends at \(Show.time(n.end)) now; it went on to \(Show.time(k.end))").\(way)")
        }
        Edits.tellMet(old, c, call)
        // A video that has to be shorter is often meant to keep all of its clips.
        if next.isEmpty, !whole.isEmpty, a > 1, main.count > 1, call.draft == nil, !call.has("keep") { call.warn("For \(c.id == p.main ? "a video" : "“\(c.name)”") of \(Show.seconds(a)) with all of its clips, take this back with undo, then: \(Show.call("trim", ["clip": .string(main.map(\.id).joined(separator: ", ")), "duration": .number((a / Double(main.count)).tidy)])).") }
        if !soft.isEmpty { said += " \(soft.joined(separator: "; "))." }
        return CommandResult("\(said) \(called(c, p)) is \(Show.time(c.duration)) long now.", data: ["duration": .number(c.duration.tidy), "deleted": .list(lost.map(\.id)), "clips": .list(next.map(\.id))])
    }

    static func duplicate(_ call: Call) throws -> CommandResult {
        let n = try call.integer("count", 1...200) ?? 1
        let (new, along, comp, old, p): ([ID], [ID], ID, Double, Project) = try call.edit { p in
            let f = try call.finder(p), named = try f.clips(), c = f.comp, asked = Titles.whole(named, c).sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }, own = Set(asked.map(\.id))
            guard let first = asked.first, let end = asked.map(\.end).max() else { throw CommandError("Say which clip.") }
            let aim = try Titles.aim(asked, call.lane(c), c, call), lane = aim.to
            let span = end - first.start, dl = lane.map { $0 - aim.from } ?? 0
            // (On the main lane it makes room for itself. Elsewhere it goes to a free one.)
            if lane != nil || first.lane == 0 { try Finder.open(lane ?? 0, c, p) }
            // A copy for another lane is meant to lie over the original, or under it.
            let later = call["to"]?.text?.trimmingCharacters(in: .whitespaces).hasPrefix("+") ?? false, time = try f.moment("to").map { later ? first.start + $0 : $0 }, over = time == nil && n == 1 && dl != 0
            if later, let time { call.warn("“to”: \(Read.quoted(call["to"] ?? .null)) was read as \(Show.seconds(time - first.start)) later than \(first.label).") }
            // A picture with its sound (which would only play twice right over the original).
            let linked = Timeline.linked(Set(asked.filter { $0.kind != .audio }.map(\.id)), in: c)
            let clips = c.clips.filter { own.contains($0.id) || (linked.contains($0.id) && !(over && $0.kind == .audio)) }.sorted { $0.start < $1.start }
            let set = Set(clips.map(\.id)), links = Dictionary(grouping: clips.compactMap(\.link)) { $0 }.filter { $1.count > 1 }.keys.sorted()
            var new: [ID] = [], along: [ID] = [], quiet: [ID] = [], meant: [Clip] = []
            // (None of them can start before 0.)
            let want = max(first.start - clips[0].start, time ?? (over ? first.start : end))
            var start = want
            for _ in 0..<n {
                var ids: [ID: ID] = [:], link: [ID: ID] = [:]
                for k in clips { ids[k.id] = p.newID("c") }
                // Copies are linked to each other, not to the originals.
                for l in links { link[l] = p.newID("l") }
                var seeds = ids, copies: [Clip] = []
                for k in clips {
                    var x = Edits.fresh(k, id: ids[k.id] ?? "", in: &p)
                    x.reseed(&seeds)
                    x.start = start + k.start - first.start
                    x.lane = Timeline.landing(k, dl, with: clips)
                    x.locked = false
                    if let q = x.parent, set.contains(q) { x.parent = ids[q] }
                    if let m = x.matte, set.contains(m.clip) { x.matte?.clip = ids[m.clip] ?? m.clip }
                    x.link = x.link.flatMap { link[$0] }
                    // At the same moment its sound would play twice.
                    if [.video, .comp].contains(x.kind), !x.muted, !k.muted, abs(x.start - k.start) < c.frame / 2 { x.muted = true; quiet.append(x.id) }
                    if own.contains(k.id) { new.append(x.id) } else { along.append(x.id) }
                    copies.append(x)
                }
                Timeline.readCopies(&copies, of: clips)
                let put = p.edit(c.id) { Timeline.place(copies, in: &$0) } ?? copies
                meant += copies.filter { new.contains($0.id) }
                // The next one comes right after this one.
                start = put.last { $0.lane == 0 && c.magnetic }?.end ?? start + span
            }
            if !quiet.isEmpty { call.warn("\(quiet.joined(separator: ", ")) \(quiet.count == 1 ? "is" : "are") muted, because the sound would play twice.") }
            // Pictures go under the words there.
            Spot.settle(meant, up: 0, call, c.id, in: &p)
            // Where the first one couldn't go.
            if case let mine = clips.filter({ own.contains($0.id) }), let i = mine.firstIndex(where: { $0.lane == aim.from }), let k = p.comp(c.id)?.clip(new[i]), case let t = want + mine[i].start - first.start {
                if time != nil, k.lane == 0, c.magnetic, abs(k.start - t) > c.frame * 0.6 { call.warn("The main lane has no gaps: \(k.id) took its place in the row and starts at \(Show.time(k.start)), not \(Show.time(t)). Clips on other lanes can be anywhere.") }
                if let lane, k.lane != lane { call.warn(Setter.missed(lane, k)) }
            }
            return ((new, along, c.id, c.duration, p), clips.count * n == 1 ? "Duplicate “\(first.name)”" : "Duplicate clips")
        }
        guard let c = p.comp(comp) else { return CommandResult("Done.") }
        let list = Titles.grouped(new.compactMap(c.clip), c)
        Edits.tellMoved(call.base?.comp(comp), c, call)
        Spot.tellUnseen(new + along, since: call.base?.comp(comp), call, comp, in: p)
        return CommandResult("Made \(Read.count(list.count, "copy").replacingOccurrences(of: "copys", with: "copies")): \(list.prefix(20).map { "\($0.name) \($0.span) \($0.lanes)" }.joined(separator: ", "))\(list.count > 20 ? "…" : "")\(Edits.with(along)).\(length(old, c, p))", data: data(new))
    }

    static func slip(_ call: Call) throws -> CommandResult {
        var held: String?
        let (id, along, old, d, comp, p): (ID, [ID], Double, Double, ID, Project) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), along = Edits.source(k, f.comp)
            guard k.kind.hasSourceTime else { throw CommandError("\(k.label) is \(k.article) clip: only video, sound and groups have a source to slip.") }
            var d = 0.0
            let from = Edits.shown(k).from
            if let j = call["in"] { d = try f.time(j, "in") - from } else if let j = call["by"] {
                guard let x = TimeText.read(j, rate: f.comp.rate, length: k.duration) else { throw CommandError("“by” is a number of seconds, like 1.5 or -0.5, not \(Read.quoted(j)).") }
                d = x
            } else { throw CommandError("Say how far: “by” (seconds) or “in” (the first second of the file to show).") }
            Timeline.slip(Set(along + [k.id]), by: d / k.speed, comp: f.comp.id, in: &p)
            let now = p.comp(f.comp.id)?.clip(k.id).map { Edits.shown($0).from } ?? 0
            held = p.comp(f.comp.id).flatMap { c in Edits.heldUp(k.id, by: d - (now - from), c, p) { Show.call("slip", ["clip": .string(k.id), "by": .number($0.tidy)]) } }
            if abs(now - from) > 1e-6, abs(now - from - d) > f.comp.frame { call.warn(held.map { "It moved by \(Show.seconds(now - from)) instead of \(Show.seconds(d)): \($0)" } ?? "There is no more of the file, so it moved by \(Show.seconds(now - from)) instead of \(Show.seconds(d)).") }
            return ((k.id, along, from, d, f.comp.id, p), "Slip “\(k.name)”")
        }
        guard let k = p.comp(comp)?.clip(id) else { return CommandResult("Done.") }
        let now = Edits.shown(k)
        if abs(now.from - old) < 1e-6 {
            let part = now.isStill ? Show.time(now.from) : Show.span(now.from, now.to)
            if let held { return CommandResult("Nothing was changed: \(held)", data: data([id])) }
            return CommandResult(abs(d) < k.speed / 1000 ? "Nothing to change: \(k.label) shows \(part) of its file already." : "Nothing was changed: \(k.label) shows \(part) of its file, and there is nothing \(d > 0 ? "after" : "before") that.", data: data([id]))
        }
        return CommandResult("\(k.label) shows \(now.isStill ? Show.time(now.from) : Show.span(now.from, now.to)) of its file now (it \(now.isStill ? "was" : "started at") \(Show.time(old)))\(Edits.with(along)).", data: data([id]))
    }

    // MARK: Lanes and groups

    static func lane(_ call: Call) throws -> CommandResult {
        // {"layer": "c5"} is a clip and not lane 5.
        if let ids = Finder.ids(call["lane"]), let set = Op.find("set") {
            var to = ["name", "muted", "locked"].reduce(into: [String: JSON]()) { $0[$1] = call[$1] }
            if let b = try call.flag("hidden") { to["enabled"] = .bool(!b) }
            throw Detour(op: set, args: ["clip": .string(ids.joined(separator: ", ")), "set": .object(to), "comp": call["comp"] ?? .null], note: "\(Read.list(ids)) \(ids.count == 1 ? "is a clip" : "are clips") and no lane, so set was used.").about(try call.projectID())
        }
        let (said, n): ([String], Int) = try call.edit { p in
            let f = try call.finder(p)
            guard let n = try call.lane(f.comp) else { throw CommandError("Say which “lane”: 0 is the main one.") }
            var l = f.comp.lane(n), said: [String] = []
            if let s = try call.text("name") { l.name = s.isEmpty ? nil : s; said.append(s.isEmpty ? "has no name" : "is called “\(s)”") }
            if let b = try call.flag("hidden") { l.hidden = b; said.append(b ? "is hidden" : "shows") }
            if let b = try call.flag("muted") { l.muted = b; said.append(b ? "is muted" : "sounds") }
            if let b = try call.flag("locked") { l.locked = b; said.append(b ? "is locked" : "is unlocked") }
            if said.isEmpty { throw CommandError("Say what to change: “name”, “hidden”, “muted” or “locked”.") }
            if !f.comp.clips.contains(where: { $0.lane == n }) { call.warn("There is no clip on lane \(n) yet.") }
            p.edit(f.comp.id) { $0.lanes[n] = l == Lane() ? nil : l }
            return ((said, n), "Change lane \(n)")
        }
        let name = Show.lane(n)
        return CommandResult("\(name.prefix(1).uppercased() + name.dropFirst()) \(Read.list(said)) now.", data: ["lane": .num(n)])
    }

    static func group(_ call: Call) throws -> CommandResult {
        let (id, inner, count, comp, p): (ID, ID, Int, ID, Project) = try call.edit { p in
            let told = call.warnings, f = try call.finder(p), named = try f.editable(), c = f.comp, all = Titles.whole(named, c)
            // (Without its window or its box a title would be a ruin, whatever is grouped with it.)
            if let t = Titles.each(all, c).map(\.title).first(where: { $0.contains(where: c.isLocked) }) { call.hush(to: told); throw Titles.held(t, t.filter(c.isLocked), "be grouped", f) }
            let list = try f.unlocked(all).sorted { $0.start < $1.start }, ids = Set(list.map(\.id)), name = try call.text("name") ?? "Group"
            guard let a = list.map(\.start).min(), let b = list.map(\.end).max(), let low = list.map(\.lane).min(), let high = list.map(\.lane).max() else { throw CommandError("Say which clips.") }
            let main = list.filter { $0.lane == 0 }
            if let x = main.first?.start, let y = main.last?.end, case let between = Timeline.lane(0, of: c).filter({ $0.start > x && $0.start < y - c.frame / 2 && !ids.contains($0.id) }), !between.isEmpty {
                throw CommandError("\(Finder.some(between)) lie\(between.count == 1 ? "s" : "") between them on the main lane. Group \(between.count == 1 ? "it" : "them") too, or only clips that follow each other.")
            }
            var n = Comp(id: p.newID("comp"), name: name, width: c.width, height: c.height, fps: c.fps)
            n.background = .clear
            n.magnetic = false
            n.shutter = c.shutter
            // The lowest picture becomes the main lane inside; sound stays below it.
            let shift = high >= 0 ? max(0, low) : low
            // They begin at 0 in there, unless something goes by when they are.
            let zero = Timeline.needClock(ids, in: c.id, p) ? 0 : a
            // What follows a clip on the other side can't do so any longer, and stays where it is.
            let rest = Set(c.clips.map(\.id)).subtracting(ids), e = Evaluator(project: p, comp: c)
            var own = c
            own.part(from: rest, e)
            n.clips = list.map { k in var k = own.clip(k.id) ?? k; k.start -= zero; k.lane -= shift; return k }
            func ties(_ k: Clip, _ to: Set<ID>) -> Bool { k.parent.map(to.contains) ?? false || k.matte.map { to.contains($0.clip) } ?? false }
            let apart = list.filter { ties($0, rest) }, loose = c.clips.filter { rest.contains($0.id) && ties($0, ids) }
            Timeline.forget(rest, in: &n)
            let from = list.map(\.lane).filter { !c.lane($0).hidden && !c.lane($0).muted }.min() ?? low
            // (A main lane that keeps its gaps makes no room.)
            let isTaken = !main.isEmpty && !c.magnetic && !Timeline.isFree(0, a, b, in: c, except: ids), lane = main.isEmpty || isTaken ? Timeline.freeLane(from: high >= 0 ? max(1, from) : from, a, b, in: c, down: high < 0, except: ids) : 0
            n.lanes = Timeline.lanes(for: list, down: shift, on: lane, in: c)
            var k = Clip(id: p.newID("c"), kind: .comp, name: name, lane: lane, start: a, duration: b - a)
            k.comp = n.id; k.sourceIn = a - zero
            if isTaken { call.warn("Another clip is in the way on the main lane, so \(k.id) went to \(Show.lane(lane)).") }
            // A transition from or to a clip that stays outside is the group's now.
            let row = list.filter { $0.lane == shift && lane == shift }
            func leaves(_ x: Clip?, after: Bool) -> Int? { x.flatMap { x in Timeline.neighbor(x, after: after, in: c).flatMap { ids.contains($0.id) ? nil : n.index(x.id) } } }
            if let i = leaves(row.first, after: false) { k.transitionIn = n.clips[i].transitionIn; n.clips[i].transitionIn = nil }
            if let i = leaves(row.last, after: true) { k.transitionOut = n.clips[i].transitionOut; n.clips[i].transitionOut = nil }
            p.comps.append(n)
            if !apart.isEmpty { call.warn("\(Finder.some(apart)) followed or showed through a clip that isn't in the group, and no longer do\(apart.count == 1 ? "es" : "").") }
            p.edit(c.id) { c in
                c.part(from: ids, e)
                c.clips.removeAll { ids.contains($0.id) }
                Timeline.forget(ids, in: &c)
                if !loose.isEmpty { call.warn("\(Finder.some(loose)) followed or showed through a clip that is in the group now, and no longer do\(loose.count == 1 ? "es" : "").") }
                c.clips.append(k)
                Timeline.pack(&c)
            }
            return ((k.id, n.id, list.count, c.id, p), list.count == 1 ? "Group “\(list[0].name)”" : "Group \(list.count) clips")
        }
        let k = p.comp(comp)?.clip(id)
        call.draft?.groups[p.id, default: [:]][inner] = p.comp(inner)?.duration
        Edits.tellMoved(call.base?.comp(comp), p.comp(comp), call)
        // (A transition goes on beyond the cut. There a group has nothing, where its clips had more of their files.)
        if let k, let c = p.comp(comp), let old = call.base, let was = old.comp(comp), case let all = Timeline.transitions(c).filter({ $0.from != nil && $0.to != nil }) {
            for w in all where w.from == id || w.to == id {
                let out = w.from == id
                guard (out ? w.end - k.end : k.start - w.start) > c.frame / 2, let o = was.clip(out ? w.to : w.from), let x = Timeline.neighbor(o, after: !out, in: was), x.kind.hasSourceTime, !Edits.shown(x).isStill else { continue }
                let h = Timeline.handles(x, in: old), isStill = out ? w.start > k.end - c.frame : w.end < k.start + c.frame
                guard (out ? h.after : h.before) > c.frame / 2 else { continue }
                // (With one more transition beside them the same would be said of that next.)
                let isLast = !all.contains { $0 != w && ([k.id, o.id].contains($0.from) || [k.id, o.id].contains($0.to)) }
                let both = was.clips.filter { $0.id == o.id || c.clip($0.id) == nil }.sorted { $0.start < $1.start }.map(\.id)
                call.warn("\(k.label) has nothing \(out ? "after" : "before") the cut \(out ? "to" : "from") \(o.id), so its picture \(isStill ? "stands still" : "runs slower") during \(EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type)\(p.isHeard(k, in: c) ? " and its sound \(out ? "stops" : "starts") at the cut" : "").\(isLast ? call.otherwise("To keep it as it was, group \(o.id) with it", call.again(["clip": .string(both.joined(separator: ", "))])) : "")")
            }
        }
        return CommandResult("\(Read.count(count, "clip")) \(count == 1 ? "is" : "are") now \(k?.label ?? id) at \(k.map { Show.span($0) } ?? ""). Inside it is composition \(inner); the clips keep their ids\((k?.sourceIn ?? 0) > 0 ? " and, because expressions read them, their times" : "").", data: data([id], ["comp": .string(inner)]))
    }

    static func ungroup(_ call: Call) throws -> CommandResult {
        let (ids, comp, p): ([ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), c = f.comp
            guard k.kind == .comp else { throw CommandError("\(k.label) is \(k.article) clip, not a group.") }
            guard Timeline.isPlain(k) else { throw CommandError("\(k.label) plays at another speed. Set its speed to 1 first, or keep it as a group.") }
            // (These its clips take over.)
            var own = k
            own.enabled = true; own.muted = false; own.parent = nil; own.matte = nil
            if let n = p.comp(k.comp), Reframe.isOther(n, c) { call.warn("It was made for a frame of \(n.width)×\(n.height): places and sizes of what is in it were changed to fit this one.") }
            guard let a = Reframe.unnest(k.id, in: c.id, &p) else { throw CommandError("What is in \(k.label) is gone.") }
            if case let x = Show.extras(own, c), !x.isEmpty { call.warn("What was set on the group itself (\(x)) is gone.") }
            if !a.loose.isEmpty { call.warn("\(Finder.some(a.loose)) followed or showed through the group, and stand\(a.loose.count == 1 ? "s" : "") alone now.") }
            if !a.unseen.isEmpty { call.warn("\(Finder.some(a.unseen)) lay outside of the part that was shown, and \(a.unseen.count == 1 ? "is" : "are") gone.") }
            for (gone, place) in [(a.lostStart, "start"), (a.lostEnd, "end")] where gone { call.warn("The transition at its \(place) is gone: no clip is there.") }
            return ((a.clips, c.id, p), "Ungroup “\(k.name)”")
        }
        return CommandResult("Took the group apart: \(Finder.some(ids.compactMap { p.comp(comp)?.clip($0) })).", data: data(ids))
    }

    // MARK: Sound and time

    static func detach(_ call: Call) throws -> CommandResult {
        let (new, comp, p): ([ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), all = try f.editable(), list = all.filter { k in k.kind == .video && p.item(k.media)?.hasAudio ?? false }
            guard !list.isEmpty else { throw CommandError("\(Finder.some(all)) \(all.count == 1 ? "has" : "have") no sound that could be taken off. It works on videos with sound.") }
            if list.count < all.count { call.warn("\(Finder.some(all.filter { k in !list.contains { $0.id == k.id } })) \(all.count - list.count == 1 ? "has" : "have") no sound of a video and stayed as before.") }
            let off = list.filter { Timeline.isDetached($0, in: f.comp) }
            guard off.count < list.count else { throw CommandError("The sound of \(Finder.some(off)) is on a lane of its own already: \(Read.list(off.flatMap { Edits.source($0, f.comp) })).") }
            if !off.isEmpty { call.warn("The sound of \(Finder.some(off)) was on a lane of its own already.") }
            let new = Timeline.detachAudio(list, comp: f.comp.id, in: &p)
            return ((new, f.comp.id, p), list.count == 1 ? "Detach the sound of “\(list[0].name)”" : "Detach the sound of \(list.count) clips")
        }
        let list = new.compactMap { p.comp(comp)?.clip($0) }
        return CommandResult("The sound is on its own now: \(list.prefix(20).map { "\($0.label) on \(Show.lane($0.lane))" }.joined(separator: ", ")). The \(list.count == 1 ? "video is" : "videos are") muted.", data: data(new))
    }

    static func freeze(_ call: Call) throws -> CommandResult {
        let (id, rest, comp, p): (ID, ID?, ID, Project) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), c = f.comp
            guard k.kind == .video || k.kind == .comp else {
                let own = JSON.string(k.id)
                throw CommandError("\(k.label) is \(k.article) clip: only videos and groups have frames to hold. " + (k.kind == .image ? "It stands still already; to show it longer: \(Show.call("set", ["project": .string(p.id), "clip": own, "duration": .number(k.duration.rounded() + 2)]))." : "In a group it can be held, too: \(Show.call("group", ["project": .string(p.id), "clip": own])), then freeze_frame with the group."))
            }
            guard var t = try f.moment("at") else { throw CommandError("Say which moment to hold in “at”.") }
            if let n = call["duration"].flatMap(Read.number), n.unit == "%", n.value > 0 { throw CommandError("“duration” is how many seconds the picture stands still. To play it at \(n.value.short)% of its speed: \(Show.call("set", ["project": .string(p.id), "clip": .string(k.id), "set": ["speed": .number((n.value / 100).tidy)]])).") }
            if !(t >= k.start - 1e-6 && t <= k.end + 1e-6), t < k.duration { call.warn("\(k.id) runs from \(Show.time(k.start)) to \(Show.time(k.end)), so \(Show.time(t)) was counted from its start."); t += k.start }
            guard t >= k.start - 1e-6, t <= k.end + 1e-6 else { throw CommandError("\(k.label) runs from \(Show.time(k.start)) to \(Show.time(k.end)); \(Show.time(t)) isn't in it.") }
            guard let made = Timeline.freeze(k.id, at: t, for: try f.length("duration") ?? 2, comp: c.id, in: &p) else { throw CommandError("\(k.label) has no frame at \(Show.time(t)).") }
            return ((made.still, made.rest, c.id, p), "Freeze “\(k.name)”")
        }
        let k = p.comp(comp)?.clip(id)
        Edits.tellMoved(call.base?.comp(comp), p.comp(comp), call)
        let more = p.comp(comp)?.clips.filter { n in n.id != id && n.id != rest && call.base?.comp(comp)?.clip(n.id) == nil } ?? [], linked = more.isEmpty ? "" : " What belongs to it was cut there too: \(Finder.some(more)) \(more.count == 1 ? "is" : "are") new."
        return CommandResult("\(k?.label ?? id) holds the frame at \(k.map { Show.span($0) } ?? "").\(rest.map { " After it the video goes on as \($0)." } ?? "")\(linked)", data: data([id], ["rest": .str(rest)]))
    }

    static func reverse(_ call: Call) throws -> CommandResult {
        let (done, ids, comp, p): ([(clip: ID, changes: [String])], [ID], ID, Project) = try call.edit { p in
            let f = try call.finder(p), clips = try f.editable(), on = try call.flag("on"), s = Setter(call: call, comp: f.comp.id, own: Set(clips.map(\.id)))
            var done: [(clip: ID, changes: [String])] = []
            // (With "all" a text among them kept the videos as they were.)
            let able = clips.filter(\.kind.hasSourceTime), rest = able.isEmpty ? [] : clips.filter { !$0.kind.hasSourceTime }
            for k in rest { call.warn("\(k.label) is \(k.article) clip: only video, sound and nested compositions can play backwards.") }
            for k in rest.isEmpty ? clips : able { if let t = try s.set(k.id, "reversed", .bool(on ?? !k.playsBackwards), in: &p) { done.append((k.id, [t])) } }
            return ((done, clips.map(\.id), f.comp.id, p), clips.count == 1 ? "Reverse “\(clips[0].name)”" : "Reverse \(clips.count) clips")
        }
        return CommandResult(done.isEmpty ? "Nothing to change." : said(done, p.comp(comp)) + ".", data: data(ids))
    }

    /// No clip was named for the ramp: the one that lies at its times.
    private static func whose(_ call: Call) throws -> CommandError {
        let f = try call.finder(call.project()), row = Timeline.lane(0, of: f.comp).filter(\.kind.hasSourceTime)
        // (A share is one of the clip, and doesn't tell which.)
        if (call["points"].map(Read.several) ?? []).contains(where: { ($0.field("time", "t", "at", "start", "position") ?? $0.array?.first)?.text?.hasSuffix("%") ?? false }) { return CommandError("Say which “clip” gets the ramp. \(f.roster())") }
        let points = (call["points"].map(Read.several) ?? []).compactMap { j -> (t: Double, v: Double)? in
            guard let t = (j.field("time", "t", "at", "start", "position") ?? j.array?.first).flatMap({ TimeText.read($0, rate: f.comp.rate, length: f.comp.duration) }), let v = (j.field("speed", "v", "value", "rate", "factor") ?? j.array?.last).flatMap({ try? Setter.speed($0, note: { _ in }) }) else { return nil }
            return (t, v)
        }
        guard let first = points.map(\.t).min(), let k = row.first(where: { abs($0.start - first) < 0.3 }) ?? row.first(where: { $0.contains(first) }) else { return CommandError("Say which “clip” gets the ramp. \(f.roster())") }
        let one = Set(points.map(\.v)).count == 1
        if one, k.props["timeRemap"]?.isAnimated != true, abs(k.speed - points[0].v) < 0.001 { return CommandError("Say which “clip” gets the ramp. \(k.label) (\(Show.span(k))) plays at \(k.speed.short)× all the way already. \(f.roster())") }
        let how: String = one ? Show.call("set", ["clip": .string(k.id), "set": ["speed": .number(points[0].v)]])
            : Show.call("speed_ramp", ["clip": .string(k.id), "points": .array(points.map { ["time": .number(max(0, $0.t - k.start).tidy), "speed": .number($0.v)] })])
        return CommandError("Say which “clip” it is about. At \(Show.time(first)) it is \(k.label) (\(Show.span(k)))\(one ? ", and one speed for all of it is no ramp" : "; “time” counts from the start of the clip"): \(how).")
    }

    static func ramp(_ call: Call) throws -> CommandResult {
        // (Once these were called slow_down and speed_up. "Run it at half speed" led to slow_down then in five of six tries: an option is read as an order.)
        let style = try call.choice("style", ["hero", "fast_to_slow", "slow_to_fast", "pulse"], also: ["fastslowfast": "hero", "slowinthemiddle": "hero", "slowmiddle": "hero", "slowdowninthemiddle": "hero", "slowmotioninthemiddle": "hero", "slowmo": "hero", "rampdown": "fast_to_slow", "slow": "fast_to_slow", "slowdown": "fast_to_slow",
                                                                                                      "rampup": "slow_to_fast", "fast": "slow_to_fast", "speedup": "slow_to_fast"])
        let smooth = try call.flag("smooth") ?? true, way = try call["slowMotion"].map { v in
            guard let w = SlowMotionWords.read(v) else { throw CommandError("“slowMotion” can be \(SlowMotionWords.all), not \(Read.quoted(v)).") }
            return w
        }
        // One speed all the way is no ramp.
        if call["clip"]?.text == "?" { throw try whose(call) }
        let points = call["points"].map(Read.several) ?? [], given = points.compactMap { ($0.field("speed", "v", "value", "rate", "factor") ?? $0.array?.last).flatMap { try? Setter.speed($0, note: { _ in }) } }
        if let v = given.first, given.count == points.count, given.allSatisfy({ $0 == v }), let x = call.handed(to: "set", without: "points", ["set": [v < 1 && way == nil ? "slowMotion" : "speed": .number(v)], "style": .null, "smooth": .null], "All points have the same speed, so it is the speed of the whole clip.") { throw x }
        if let j = call["speed"] {
            let v = try Setter.speed(j, note: call.warn)
            if style == nil, points.isEmpty { if let x = call.handed(to: "set", without: "points", ["set": [v < 1 && way == nil ? "slowMotion" : "speed": .number(v)], "speed": .null, "smooth": .null], "") { throw x } }
            else { call.warn("“speed” is one speed all through and no ramp, so beside \(style == nil ? "“points”" : "a “style”") it was left out.") }
        }
        // Several clips: each gets it, or each picture when there is music among them.
        if let all = try? call.finder(call.project()).editable(), all.count > 1, let batch = Op.find("batch"), let one = call.handed(to: call.op.name, without: "", [:], "")?.args {
            let moving = all.filter(\.kind.hasSourceTime), seen = moving.filter(\.kind.isVisual), list = seen.isEmpty ? moving : seen, rest = all.filter { k in !list.contains { $0.id == k.id } }
            if list.count > 1 { throw Detour(op: batch, args: ["project": one["project"] ?? .null, "ops": .array(list.map { .object(one.merging(["op": "speed_ramp", "clip": .string($0.id)]) { $1 }) })], note: "Each of \(Finder.some(list)) gets the ramp by itself.\(rest.isEmpty ? "" : " \(Finder.some(rest)) stayed as \(rest.count == 1 ? "it was" : "they were").")") }
        }
        let (id, comp, was, speeds, p): (ID, ID, Double, String, Project) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), c = f.comp
            guard k.kind.hasSourceTime else { throw CommandError("\(k.label) is \(k.article) clip: only videos, sound and groups have a speed.") }
            let full = Timeline.sourceLength(k, in: p) ?? .infinity
            if Edits.shown(k).isStill { throw Edits.noSpeed(k) }
            // The part it plays now, the same way round.
            let was = Edits.played(k, c), from = was.from, to = min(full, was.to), back = k.playsBackwards, most = back ? from + to : full
            guard to - from > c.frame * 4 else { throw CommandError("\(k.label) is too short for a speed ramp.") }
            // Time in the clip, second of the file, speed there.
            var keys: [(t: Double, s: Double, v: Double)] = []
            /// Speeds at parts of the footage: how long each part takes follows from them.
            func shared(_ marks: [(at: Double, v: Double)]) {
                var t = 0.0
                for (i, m) in marks.enumerated() {
                    if i > 0 { let q = marks[i - 1]; t += (to - from) * (m.at - q.at) / (smooth ? (m.v + q.v) / 2 : q.v) }
                    keys.append((t, from + (to - from) * m.at, m.v))
                }
            }
            // "0%", "50%", "100%". The start and the end are the same places in seconds, and another second among them is what shows then.
            func part(_ j: JSON) -> Double? { Read.number(j).flatMap { $0.unit == "%" ? ($0.value / 100).clamped(0, 1) : nil } }
            func share(_ j: JSON) -> Double? {
                if let s = j.text, !s.contains(where: \.isNumber) { return TimeText.read(j, rate: c.rate, length: 1) }
                guard part(j) == nil, let t = TimeText.read(j, rate: c.rate, length: k.duration) else { return part(j) }
                if t < c.frame / 2 || t > k.duration - c.frame / 2 { return t < c.frame / 2 ? 0 : 1 }
                let x = k.props["timeRemap"] == nil ? t / k.duration : ((back ? to - k.sourceTime(at: t) : k.sourceTime(at: t) - from) / (to - from)).clamped(0, 1)
                call.warn("“time”: \(Read.quoted(j)) stands beside percents, so it was read as \((x * 100).short)%: what \(k.id) showed at \(Show.seconds(t)).")
                return x
            }
            let places = points.compactMap { $0.field("time", "t", "at", "start", "position") ?? $0.array?.first }, shares = places.contains { part($0) ?? 0 > 0 } ? places.compactMap(share) : []
            if !points.isEmpty, shares.count == points.count {
                var marks = try zip(shares, points).map { s, j -> (at: Double, v: Double) in
                    guard let v = j.field("speed", "v", "value", "rate", "factor") ?? j.array?.last else { throw CommandError("Every point needs a “speed”: {\"time\": \"50%\", \"speed\": 0.4}.") }
                    return (s, try Setter.speed(v, note: call.warn))
                }.sorted { $0.at < $1.at }
                if let a = marks.first, a.at > 0 { marks.insert((0, a.v), at: 0) }
                if let z = marks.last, z.at < 1 { marks.append((1, z.v)) }
                shared(marks)
            } else if !points.isEmpty {
                var pts = try points.enumerated().map { i, j -> (t: Double, v: Double) in
                    guard let tj = j.field("time", "t", "at", "start", "position") ?? j.array?.first, let vj = j.field("speed", "v", "value", "rate", "factor") ?? j.array?.last, let t = TimeText.read(tj, rate: c.rate, length: k.duration) else { throw CommandError("Point \(i + 1) of the ramp needs a time and a speed, like {\"time\": 1.5, \"speed\": 0.4}.") }
                    return (max(0, t), try Setter.speed(vj, note: call.warn))
                }.sorted { $0.t < $1.t }
                if pts[0].t > 0 { pts.insert((0, pts[0].v), at: 0) }
                var s = from
                for (i, q) in pts.enumerated() {
                    if i > 0 { s += (q.t - pts[i - 1].t) * (smooth ? (q.v + pts[i - 1].v) / 2 : pts[i - 1].v) }
                    keys.append((q.t, s, q.v))
                }
            } else {
                switch style ?? "hero" {
                case "fast_to_slow": shared([(0, 2.5), (0.45, 2.5), (0.6, 0.45), (1, 0.45)])
                case "slow_to_fast": shared([(0, 0.45), (0.3, 0.45), (0.5, 2.5), (1, 2.5)])
                case "pulse": shared([(0, 2), (0.18, 2), (0.26, 0.5), (0.36, 0.5), (0.46, 2), (0.58, 2), (0.66, 0.5), (0.76, 0.5), (0.86, 2), (1, 2)])
                default: shared([(0, 2.5), (0.38, 2.5), (0.47, 0.4), (0.6, 0.4), (0.69, 2.5), (1, 2.5)])
                }
                if style == nil { call.warn("No “style” or “points” were given, so it is a “hero” ramp: fast, slow in the middle, fast.") }
            }
            guard let last = keys.last else { throw CommandError("The ramp has no points.") }
            // Goes on until the footage it showed before is used up, never past the end of the file.
            if last.s < to - 1e-6 { keys.append((last.t + (to - last.s) / last.v, to, last.v)) }
            if let i = keys.firstIndex(where: { $0.s > most + 1e-6 }), i > 0 {
                let a = keys[i - 1], b = keys[i], left = most - a.s, k2 = smooth ? (b.v - a.v) / max(1e-9, b.t - a.t) : 0
                let d = abs(k2) < 1e-9 ? left / a.v : ((a.v * a.v + 2 * k2 * left).squareRoot() - a.v) / k2
                keys = Array(keys[..<i]) + (d > 1e-6 ? [(a.t + d, most, a.v + k2 * d)] : [])
                call.warn("\(back ? "It gets to the start of the file" : "The file ends") before the last points of the ramp, so the clip ends there.")
            }
            let end = c.snapToFrame(keys[keys.count - 1].t)
            /// (Backwards it goes down from the last second of the part, just as fast.)
            func second(_ s: Double) -> Double { back ? from + to - s : s }
            func pace(_ v: Double) -> Double { back ? -v : v }
            var q = Prop(.number(second(from)))
            for (i, x) in keys.enumerated() {
                // Two speeds at one place: it gets there with the first and goes on with the other.
                if let z = q.keys.last, x.t - z.t < 1e-6 {
                    if smooth { q.keys[q.keys.count - 1].outEase = [Ease(speed: i == keys.count - 1 ? 0 : pace(x.v))] }
                    continue
                }
                var n = Keyframe(x.t, .number(second(x.s)))
                if smooth {
                    // One third of the way with these speeds makes the speed change evenly.
                    n.into = .bezier; n.out = .bezier
                    n.intoEase = [Ease(speed: pace(x.v))]; n.outEase = [Ease(speed: i == keys.count - 1 ? 0 : pace(x.v))]
                }
                q.keys.append(n)
            }
            // Sound that was taken off needs the same ramp. That works when it plays the same part.
            let moving = Set(c.clips.filter { $0.playsVideo(in: p) }.map(\.id)), twins = Edits.twins(k, c).map(\.id), rest = Edits.source(k, c).filter { !twins.contains($0) }
            for i in [k.id] + twins {
                Timeline.setSpeed(i, 1, keepLength: true, comp: c.id, in: &p)
                Edits.change(i, c.id, in: &p) { x in
                    x.props["timeRemap"] = q
                    x.sourceIn = from
                    x.speed = 1
                    x.reversed = false
                    // Measured on moving shots, new frames in between are much nearer to what a faster camera takes than anything else.
                    if moving.contains(i), way != nil || x.slowMotion == .repeatFrames { x.slowMotion = way ?? .opticalFlow }
                }
                // Its new length pushes or pulls what follows.
                Timeline.setLength(i, end, comp: c.id, in: &p)
            }
            Spot.settle(k, call, c.id, in: &p)
            if !rest.isEmpty { call.warn("\(Read.list(rest)) \(rest.count == 1 ? "is" : "are") linked to \(k.id) but \(rest.count == 1 ? "plays" : "play") another part of the file, so the speed stayed as it was there and the two aren't in step any more.") }
            let words = keys.map { "\($0.v.short)× at \(Show.time($0.t))" }.joined(separator: ", ")
            return ((k.id, c.id, k.duration, words, p), "Speed ramp on “\(k.name)”")
        }
        let k = p.comp(comp)?.clip(id)
        let heard = k.map { x in !x.muted && (x.prop("volume").isAnimated || x.prop("volume").value.number > 0) } ?? false
        if k?.kind != .audio, heard, p.item(k?.media)?.hasAudio ?? false { call.warn("Its sound changes speed too. Mute it with set (\"muted\": true) if music plays.") }
        Edits.tellMoved(call.base?.comp(comp), p.comp(comp), but: [id], call)
        let filled = k?.slowMotion == .opticalFlow ? " Between its frames new ones are made, so it moves smoothly where it is slow (“slowMotion”: “opticalFlow”)." : ""
        // (First, because who says "slow down" mostly means one slow speed.)
        let tip = ["slow", "slowdown", "slowmo"].contains(Easing.key(call["style"]?.text ?? "")) ? "This is a ramp: \(points.isEmpty ? "\(id) starts fast and ends slow" : "the speed of \(id) changes, as “points” says"). For slow motion all through instead: \(Show.call("set", ["clip": .string(id), "set": ["speed": 0.5]])).\n" : ""
        let long = Show.seconds(k?.duration ?? 0), old = Show.seconds(was)
        return CommandResult("\(tip)\(k?.label ?? id) now runs \(k?.playsBackwards ?? false ? "backwards " : "")at \(speeds). It is \(long) long\(old == long ? "" : " (was \(old))").\(filled)", data: data([id], ["duration": .number((k?.duration ?? 0).tidy)]))
    }

    static func replace(_ call: Call) throws -> CommandResult {
        let before = try call.project(), items = try Media.sources(call["media"] ?? .null, call, try call.finder(before))
        guard items.count == 1 else { throw CommandError("One file at a time.") }
        let (text, id): (String, ID) = try call.edit { p in
            let f = try call.finder(p), k = try f.editable(one: "clip"), m = Edits.media(items[0], in: &p), c = f.comp
            guard [.video, .image, .audio].contains(k.kind) else { throw CommandError("\(k.label) is \(k.article) clip: only clips that show a file can get another one.") }
            guard (k.kind == .audio) == (m.kind == .audio) else { throw CommandError("\(k.label) is \(k.article) clip and \(m.label) is \(m.kind.rawValue). Sound can only be swapped for sound, and pictures for pictures or videos.") }
            let from = m.kind == .image ? 0 : try call["in"].map { try f.time($0, "in") } ?? 0
            // A ramp or a still is a curve in the seconds of the old file. It goes on in those of the new one, where that is long enough for it.
            let part = Edits.shown(k), curve = m.kind != .image && k.hasTimeCurve ? k.props["timeRemap"] : nil, stays = curve.map { $0.expression == nil && from + part.to - part.from < m.duration + c.frame } ?? false
            if m.kind != .image {
                guard from < m.duration - 0.01 else { throw CommandError("“in” is \(Show.time(from)), but \(m.label) is only \(Show.time(m.duration)) long.") }
                let room = (m.duration - from) / k.speed
                if !stays, room < k.duration - c.frame { call.warn("\(m.label) has only \(Show.seconds(room)) from there, so the clip got shorter (it was \(Show.seconds(k.duration))).") }
            }
            Timeline.swap(k.id, to: m, from: from, comp: c.id, in: &p)
            if stays, var r = curve {
                r.value = .number(r.value.number + from - part.from)
                for i in r.keys.indices { r.keys[i].v = .number(r.keys[i].v.number + from - part.from) }
                Edits.change(k.id, c.id, in: &p) { $0.props["timeRemap"] = r }
                if let n = p.comp(c.id)?.clip(k.id), n.duration < k.duration - c.frame / 2 { Timeline.trim(k.id, atStart: false, to: n.start + k.duration, comp: c.id, in: &p) }
            } else if k.playsBackwards, m.kind != .image { p.edit(c.id) { Timeline.reverse(k.id, in: &$0) } }
            let n = p.comp(c.id)?.clip(k.id) ?? k, old = Edits.source(k, c), lost = curve != nil && !stays
            if !old.isEmpty { call.warn("\(Read.list(old)) \(old.count == 1 ? "is" : "are") linked to it and still \(old.count == 1 ? "plays" : "play") the old file.") }
            return (("\(n.label) shows \(m.label) now, with the movement and effects it had\(lost ? ", but without its speed ramp: that needs \(Show.seconds(part.to - part.from)) of the file. A new one: \(Show.call("speed_ramp", ["clip": .string(k.id), "style": "hero"]))" : "").", k.id), "Replace the file of “\(k.name)”")
        }
        if let c = call.edited?.comps.first(where: { $0.clip(id) != nil }) { Edits.tellMoved(call.base?.comp(c.id), c, but: [id], call) }
        // (It fills the frame because the picture before it did, and of one with another shape much can be lost.)
        if let was = call.base.flatMap({ beyond(id, $0) }), was.fills {
            func cut(_ p: Project) -> String? {
                guard let k = p.comps.lazy.compactMap({ $0.clip(id) }).first, let now = beyond(id, p), now.lost > 0.1, abs(now.shape / was.shape - 1) > 0.03 else { return nil }
                let at = k.prop("position"), size = k.prop("scale"), large = !size.isAnimated && size.value.point.x > 100
                guard k.fit == .fill || large else { return nil }
                var set: [String: JSON] = large ? ["scale": 100] : [:]
                if k.fit == .fill { set["fit"] = "fit" }
                if !at.isAnimated, at.value.point != .zero { set["position"] = "center" }
                return "\(k.label) \(k.fit == .fill ? "fills the frame" : "is \(size.value.point.x.rounded().short)% large") like the picture before it, so \(Int((now.lost * 100).rounded()))% of it is cut off. To show all of it: \(Show.call("set", ["clip": .string(id), "set": .object(set)]))."
            }
            if let d = call.draft { if let p = try? call.projectID() { d.late.append((p, cut)) } } else if let s = call.edited.flatMap(cut) { call.warn(s) }
        }
        return CommandResult(text, data: data([id]))
    }

    /// Whether a picture fills the frame in the middle of its time, how much of it lies outside then, and its width by its height.
    private static func beyond(_ id: ID, _ p: Project) -> (fills: Bool, lost: Double, shape: Double)? {
        guard let c = p.comps.first(where: { $0.clip(id) != nil }), let k = c.clip(id), k.kind.isVisual, let b = Sizing.box(k, p, c, at: k.start + k.duration / 2) else { return nil }
        let w = c.size.x, h = c.size.y, x = min(b.max.x, w / 2) - max(b.min.x, -w / 2), y = min(b.max.y, h / 2) - max(b.min.y, -h / 2), all = (b.max.x - b.min.x) * (b.max.y - b.min.y)
        return all > 1 ? (x > w - 2 && y > h - 2, 1 - max(0, x) * max(0, y) / all, (b.max.x - b.min.x) / (b.max.y - b.min.y)) : nil
    }
}
