import EditCore
import EditRender
import Foundation

/// Commands of other programs ("mute", "zoom_in", "concat"), and effects and movements sent as if they were commands ("vhs", "add_glow", "fade_in").
/// Each stands for a command here. What was understood is told, so the right name can be used the next time.
enum Habits {
    /// The command a word stands for; what goes with it is added to the arguments, unless something else was said.
    static func command(_ word: String, _ given: inout [String: JSON]) -> (op: Op, note: String)? {
        timed(&given)
        guard let (name, all) = known(Easing.key(word), &given) ?? switched(word, given) ?? several(word, &given) ?? gone(word, &given) ?? library(word, given) ?? built(word, &given), let op = Op.find(name) else { return nil }
        let more = all.filter { k, _ in !given.contains { op.arg(k)?.answers(to: Easing.key($0.key)) ?? (Easing.key($0.key) == Easing.key(k)) } }
        given.merge(more) { $1 }
        // (How long a fade takes, the stretch beside it can say otherwise.)
        let isTimed = given.keys.contains(where: Stretch.isEnd), with = more.filter { !isTimed || !["fadeIn", "fadeOut"].contains($0.key) }.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \($0.value.string())" }.joined(separator: ", ")
        if name == "delete_clips", hasSound(word) { return (taking(word, op), "“\(word)” is called set here, with \"muted\": true. For a clip that is only a sound it is delete_clips.") }
        return (name == "delete_clips" ? taking(word, op) : name == "set" ? lasting(word, about(word, op)) : about(word, op), "“\(word)” is called \(name) here\(with.isEmpty ? "" : ", with \(with)").")
    }

    /// "out_ms": 500 beside "fade", "duration_seconds": 2 beside "mute".
    private static func timed(_ given: inout [String: JSON]) {
        for (k, v) in given.sorted(by: { $0.key < $1.key }) { if let t = Call.time(k, v), given[t.name] == nil { (given[k], given[t.name]) = (nil, t.value) } }
    }

    /// "fade" joins two clips, or all of them, unless it says which end is meant: {"in": 1, "out": 2}, {"type": "out"}. Then the clip fades there, or the
    /// whole video when none is named.
    static func fade(_ word: String, _ given: inout [String: JSON]) -> (op: Op, note: String)? {
        let key = Easing.key(word), both = ["fadeinout", "fadeinandout", "addfadeinout", "fadeinfadeout"].contains(key)
        guard both || ["fade", "addfade", "applyfade", "fadeclip", "fadevideo"].contains(key) else { return nil }
        var o = given
        for box in ["arguments", "args", "input", "parameters", "params", "settings"] { if let inner = o[box].map({ Call.unpacked($0) })?.object { o[box] = nil; o.merge(inner) { a, _ in a } } }
        timed(&o)
        var ends = Motion.fades(&o)
        if ends.isEmpty, both { ends = [(false, nil), (true, nil)] }
        guard !ends.isEmpty else { return nil }
        if o.keys.contains(where: { ["clip", "clips", "clipid", "clipids", "id", "ids", "target"].contains(Easing.key($0)) }) {
            o["motion"] = ends.count == 2 ? "fade" : ends[0].out ? "fade out" : "fade in"
            if ends.count == 2 { for e in ends { o[e.out ? "out" : "in"] = e.long ?? true } } else if let l = ends[0].long { o["duration"] = o["duration"] ?? l }
            given = o
            return Op.find("apply_motion").map { ($0, "“\(word)” is called apply_motion here, with \"motion\": \"fade in\" or \"fade out\".") }
        }
        func at(_ out: Bool) -> JSON { out ? "end" : 0 }
        let note = "“\(word)” is called add_transition here, with \"at\": 0 for the start of the video and \"end\" for its end."
        if ends.count == 2, ends[0].long != ends[1].long, o["duration"] == nil, let batch = Op.find("batch"), let a = Op.find("add_transition") {
            let whose = o.filter { Missing.project(in: [$0.key: $0.value]) }, rest = o.filter { whose[$0.key] == nil }
            given = whose.merging(["ops": .array(ends.map { e in .object(rest.merging(["op": .string(a.name), "at": at(e.out), "duration": e.long ?? .null]) { $1 }) })]) { $1 }
            // (Two steps for us, and one for whoever sent it, in a batch as well.)
            return (Op(a.name, a.group, a.use, a.about, a.args, aliases: a.aliases, order: a.order, example: a.example) { call in
                throw Detour(op: batch, args: ["project": .string(try call.projectID()), "ops": call.takeRest { $0 == "ops" }.first?.value ?? .null], note: "")
            }, note)
        }
        o["at"] = ends.count == 2 ? "0, end" : at(ends[0].out)
        if let l = ends[0].long { o["duration"] = o["duration"] ?? l }
        given = o
        return Op.find("add_transition").map { ($0, note) }
    }

    /// Only which command it would be.
    static func op(_ word: String) -> Op? { var none: [String: JSON] = [:]; return command(word, &none)?.op }

    private static func known(_ key: String, _ given: inout [String: JSON]) -> (String, [String: JSON])? {
        func has(_ names: String...) -> Bool { given.keys.contains { names.contains(Easing.key($0)) } }
        switch key {
        case "mute", "muteclip", "muteaudio": return ("set", ["muted": true])
        case "unmute", "unmuteclip": return ("set", ["muted": false])
        case "hide", "hideclip", "disable", "disableclip": return ("set", ["enabled": false])
        case "unhide", "unhideclip", "enable", "enableclip": return ("set", ["enabled": true])
        case "lock", "lockclip": return ("set", ["locked": true])
        case "unlock", "unlockclip": return ("set", ["locked": false])
        case "flip", "flipclip", "mirror", "mirrorclip", "fliphorizontal":
            // {"direction": "vertical"}, {"vertical": true}
            let way = given.keys.sorted().first { ["direction", "axis", "way", "orientation", "mode"].contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0) }
            let sides = given.filter { ["horizontal", "horizontally", "vertical", "vertically"].contains(Easing.key($0.key)) }
            if way == nil || sides.values.allSatisfy({ $0.bool == false }) { for k in sides.keys { given[k] = nil } }
            return ("set", ["flip": way ?? (sides.isEmpty ? "horizontal" : .object(sides))])
        case "flipvertical": return ("set", ["flip": "vertical"])
        case "slowmotion", "slowmo", "slowdown", "slowdownclip", "slowdownvideo", "slowclip", "speedup", "fastforward", "speedupclip", "speedupvideo", "timelapse", "hyperlapse":
            // "factor": 2 is twice as slow for the one and twice as fast for the other.
            let slow = key.hasPrefix("slow"), much = given.keys.first { ["factor", "rate", "multiplier", "amount", "times", "by", "value", "ratio"].contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0) }.flatMap(Read.number)
            let k = much.map { $0.unit == "%" ? $0.value / 100 : $0.value }.flatMap { $0 > 0 ? $0 : nil } ?? (key.hasSuffix("lapse") ? 8 : 2)
            // (Slow motion is smooth: see `Setter.slowMotion`.)
            if slow, let own = given.keys.first(where: { Easing.key($0) == "speed" }) { given["slowMotion"] = given.removeValue(forKey: own) }
            return ("set", [slow ? "slowMotion" : "speed": .number(((k > 1) == slow ? 1 / k : k).tidy)])
        case "swap", "swapclips", "swaporder", "switchclips", "exchangeclips":
            // Two clips, however they are called, or a list of them.
            let names = given.keys.filter { Easing.key($0).contains("clip") || ["a", "b", "first", "second", "from", "to", "with", "id1", "id2", "id", "ids", "target"].contains(Easing.key($0)) }.sorted()
            let two = names.flatMap { given[$0].map { Call.unpacked($0).strings ?? [] } ?? [] }.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            guard two.count == 2 else { return nil }
            for n in names { given[n] = nil }
            return ("move", ["clip": .string(two[0]), "swap": .string(two[1])])
        case "speed", "opacity", "volume", "scale", "position": return valued(key, &given)
        case "rotate", "rotateclip": return valued("rotation", &given)
        case "scaleclip", "resize": return valued("scale", &given)
        // (Its length is a size, too.)
        case "resizeclip": return has("start", "end", "in", "out", "from", "to", "until", "duration", "length", "seconds", "newstart", "newend", "newduration") ? ("trim", [:]) : valued("scale", &given)
        case "setduration", "changeduration", "adjustduration", "setlength", "changelength":
            guard !has("duration", "length", "from", "start", "end", "in", "out"), let k = given.keys.sorted().first(where: { ["value", "seconds", "time", "amount", "to", "new", "newduration", "newlength"].contains(Easing.key($0)) }) else { return ("trim", [:]) }
            return ("trim", ["duration": given.removeValue(forKey: k) ?? .null])
        case "positionclip", "reposition", "repositionclip": return valued("position", &given)
        case "rename", "renameclip": return valued("name", &given)
        case "center", "centerclip": return ("set", ["position": "center"])
        case "setportrait", "makeportrait", "setvertical", "makevertical", "converttovertical", "setsquare", "makesquare", "setlandscape", "makelandscape": return ("update_project", ["format": .string(["portrait", "vertical", "square"].first(where: key.hasSuffix) ?? "landscape")])
        case _ where ["croptosquare", "cropsquare", "converttosquare", "converttoportrait", "converttolandscape", "resizecanvas", "canvassize", "reframe", "reframevideo", "autoreframe"].contains(key) && !has("clip", "clips", "clipid", "clipids", "id", "target"):
            return ("update_project", ["square", "portrait", "landscape"].first(where: key.hasSuffix).map { ["format": .string($0)] } ?? [:])
        case "setframerate", "setvideoframerate", "changeframerate": return ("update_project", given.keys.first { ["value", "rate", "to"].contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0) }.map { ["fps": $0] } ?? [:])
        // (“Remove noise” is about the picture of a video.)
        case "denoiseaudio", "cleanaudio", "cleanupaudio", "removebackgroundnoise", "reducebackgroundnoise": return ("add_effect", ["effect": "voiceIsolation"])
        case "styletext", "settextstyle", "transform", "transformclip": return ("set", [:])
        case "removeaudio", "removesound", "deleteaudio", "stripaudio": return ("delete_clips", [:])
        // Without a clip the whole video is meant.
        case _ where ["fadeout", "fadetoblack", "addfadeout", "endfade"].contains(key) && !has("clip", "clips", "clipid", "clipids", "id", "target"): return ("add_transition", ["clip": "all", "side": "end"])
        case _ where ["fadein", "fadefromblack", "addfadein"].contains(key) && !has("clip", "clips", "clipid", "clipids", "id", "target"): return ("add_transition", ["at": 0])
        // Music that is only to end does so with the picture. "trim_music" {"end": 5} says where, and a clip that is to fade out does.
        case _ where ["trimmusic", "cutmusic", "fadeoutmusic"].contains(key) && given.keys.allSatisfy { ["project", "projectid", "comp"].contains(Easing.key($0)) || key != "fadeoutmusic" && (Easing.key($0) == "clips" || Finder.isClip($0)) }: return ("end_with_picture", [:])
        case _ where ["setcaptions", "setsubtitles"].contains(key) && has("captions", "subtitles", "lines", "segments", "srt"): return ("add_captions", [:])
        case "lowermusic", "turndownmusic", "reducemusic", "quietmusic", "softermusic", "quietermusic", "lowerthemusic":
            // Under a voice, unless it is said how loud or by how much.
            guard let k = given.keys.sorted().first(where: { ["by", "to", "volume", "level", "amount", "percent", "value"].contains(Easing.key($0)) }), let v = given[k].flatMap(Read.number) else { return ("duck_music", [:]) }
            given[k] = nil
            return ("set", ["clip": "music", "volume": Easing.key(k) == "by" || Easing.key(k) == "amount" ? .string("-\(abs(v.value).tidy.short)\(v.unit == "db" ? " dB" : "%")") : .string("\(v.value.tidy.short)\(v.unit == "db" ? " dB" : "%")")])
        case "setaspectratio", "changeaspectratio", "setaspect", "changeaspect", "aspectratio", "setfps", "changefps", "setprojectname", "changeprojectname", "renameproject":
            // {"value": "9:16"}, {"to": "Holiday"}
            let what = key.contains("aspect") ? "aspect" : key.contains("name") ? "name" : "fps"
            if !has(what), let k = given.keys.sorted().first(where: { ["value", "to", "new", "newname", "ratio", "rate", "title", "target"].contains(Easing.key($0)) }) { given[what] = given.removeValue(forKey: k) }
            return ("update_project", [:])
        case "audiofadein", "fadeinaudio", "fadeinmusic", "musicfadein", "audiofadeout", "fadeoutaudio", "fadeoutmusic", "musicfadeout", "fadeaudio", "fademusic":
            // {"in": 1, "out": 2}, {"type": "in"}. (Beside a start or an end a length says how long after it: see `lasting`.)
            let ends = Motion.fades(&given), own: Bool? = key.contains("fadein") ? false : key.contains("fadeout") ? true : nil, words = given.keys.contains(where: Stretch.isEnd) || has("at") ? ["seconds", "value"] : ["duration", "seconds", "length", "time", "value"]
            let time = given.keys.first { words.contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0) } ?? 1
            var fades = Dictionary(ends.map { ($0.out ? "fadeOut" : "fadeIn", $0.long ?? time) }) { a, _ in a }
            if own != nil || fades.isEmpty, case let k = own ?? true ? "fadeOut" : "fadeIn" { fades[k] = fades[k] ?? time }
            return ("set", fades)
        case "crop", "cropclip", "cropvideo":
            // {"left": 10, "right": 10}: how much goes at each side.
            let sides = given.filter { ["left", "right", "top", "bottom"].contains(Easing.key($0.key)) }
            // {"aspect": "1:1"} without a clip is about the whole video.
            if sides.isEmpty, has("aspect", "aspectratio", "ratio", "format"), !has("clip", "clips", "clipid", "clipids", "id", "target") { return ("update_project", [:]) }
            guard !sides.isEmpty else { return nil }
            for k in sides.keys { given[k] = nil }
            return ("set", ["crop": .object(Dictionary(sides.map { (Easing.key($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }))])
        case "zoom", "zoomin", "slowzoom", "addzoom", "zoomeffect", "addzoomeffect", "pushin", "zoomout", "pullout", "zoomto":
            if !has("from", "to", "keyframes", "startscale", "endscale"), let k = given.keys.sorted().first(where: { ["scale", "zoom", "level", "zoomlevel", "factor", "zoomfactor", "percent", "percentage", "value"].contains(Easing.key($0)) }), let v = given.removeValue(forKey: k) {
                // (Out of 120% goes to 100%, and in from 80%.)
                let n = Read.number(v).map { $0.unit != "%" && abs($0.value) <= 10 ? $0.value * 100 : $0.value } ?? 100, isBack = ["zoomout", "pullout"].contains(key) ? n > 100 : key != "zoomto" && n < 100
                given[isBack ? "from" : "to"] = v
                if isBack { given["to"] = 100 }
            }
            if has("from", "to", "keyframes", "start_scale", "end_scale", "startscale", "endscale") { return ("animate", ["property": "scale"]) }
            return ("apply_motion", ["motion": key == "zoomout" || key == "pullout" ? "Slow Pull Out" : "Slow Push In"])
        // (The whip pan is a transition.)
        case "pan", "panclip": return has("value", "pan", "balance") ? valued("pan", &given) : ("apply_motion", ["motion": "pan"])
        case "gettexts", "gettext", "listtexts", "readtexts", "readtext": return ("get_clip", ["clip": "texts"])
        case "getcaptions", "getcaption", "listcaptions", "readcaptions", "getsubtitles", "listsubtitles", "readsubtitles": return ("get_clip", ["clip": "captions"])
        // "move_to_top_right", "move_to_end"
        case _ where key.hasPrefix("moveto") && !["movetofront", "movetoback"].contains(key):
            let s = String(key.dropFirst(6))
            if ["start", "beginning", "end"].contains(s) { return ("move", ["to": .string(s)]) }
            if ["lane", "track", "layer", "time", "position"].contains(s) { return ("move", [:]) }
            let spot = ["top", "bottom", "upper", "lower"].first(where: s.hasPrefix).map { ($0 + " " + s.dropFirst($0.count)).trimmingCharacters(in: .whitespaces) } ?? s
            return s.isEmpty ? ("move", [:]) : ParamSpec.namedSpot(spot) == nil ? nil : ("move", ["to": .string(spot)])
        case "order", "orderclip", "arrange", "zindex", "setzindex", "zorder", "setlayer", "changelayer", "layerorder", "setlayerorder", "reorderlayers", "changelane":
            if let k = given.keys.first(where: { ["to", "position"].contains(Easing.key($0)) }), ["top", "bottom", "above", "below"].contains(Easing.key(given[k]?.text ?? "")) { given["lane"] = given.removeValue(forKey: k) }
            return ("move", [:])
        case "bringtofront", "bringforward", "movetofront", "raise", "moveup": return ("move", ["lane": "front"])
        case "sendtoback", "sendbackward", "sendbackwards", "movetoback", "movedown": return ("move", ["lane": "back"])
        case "merge", "mergeclips", "join", "joinclips", "combine", "combineclips", "compoundclip", "nestclips": return has("files", "media", "paths", "videos") ? ("add_clip", [:]) : ("group", [:])
        case "concat", "concatenate", "concatclips", "concatvideos", "concatenateclips", "concatenatevideos", "mergevideos", "joinvideos", "stitch", "addclips", "addvideos", "addimages", "addphotos",
             "addbackgroundmusic", "addmusictrack", "addaudiotrack", "addvoiceover", "addsoundeffect": return ("add_clip", [:])
        case "overlay", "addoverlay", "overlayvideo", "overlayimage", "addvideooverlay", "addimageoverlay": return ("add_clip", ["how": "connect"])
        case "pictureinpicture", "addpictureinpicture", "pip", "addpip": return ("add_clip", ["how": "connect", "scale": 32, "position": "bottom right"])
        case "setinout", "setinpoint", "setoutpoint", "setworkarea", "setrange", "setexportrange":
            func take(_ names: String...) -> String? { given.keys.first { names.contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0)?.text } }
            let a = take("in", "start", "from", "inpoint", "starttime"), b = take("out", "end", "to", "outpoint", "endtime")
            return ("update_project", a == nil && b == nil ? [:] : ["range": .string("\(a ?? "0") - \(b ?? "end")")])
        case "lowerthird", "addlowerthird", "createlowerthird", "makelowerthird": return third(&given)
        case "removebackground", "removebg", "backgroundremoval": return ("add_effect", ["effect": "cutout"])
        case "applypreset", "usepreset", "addpreset", "setpreset":
            // What it is called tells what it is.
            guard let k = given.keys.first(where: { ["preset", "name", "presetname", "presetid"].contains(Easing.key($0)) }), let name = given[k]?.text, let r = library(name, ["clip": true]) else { return nil }
            given[k] = nil
            return r
        case "panandzoom", "panzoom": return ("apply_motion", ["motion": "Ken Burns"])
        case "lift", "liftclip": return ("delete_clips", ["ripple": false])
        case "deleteallexcept", "removeallexcept", "deleteeverythingexcept", "removeeverythingexcept", "deleteallbut", "removeallbut", "keeponly":
            guard let k = given.keys.sorted().first(where: { k in Finder.isClip(k) || Arg.clips.answers(to: Easing.key(k)) || ["except", "keep", "name", "text", "title", "type", "kind"].contains(Easing.key(k)) || rows.contains(Easing.key(k)) }), let v = given.removeValue(forKey: k) else { return nil }
            return ("delete_clips", ["clip": "all", "except": rows.contains(Easing.key(k)) ? .string("lane \(v.text ?? "")") : v])
        case "erase", "eraseclip": return ("delete_clips", [:])
        // (split asks which of the two is meant: that it goes, or that only this stays.)
        case "extract", "extractclip", "extractsegment", "extractpart", "extractrange", "extractsection", "extractvideo", "extractportion": return (Stretch(given)?.to == nil ? "delete_range" : "split", [:])
        // Of a clip, or of a stretch of time.
        case "rippledelete", "rippledeleteclip": return has("clip", "clips", "clipid", "clipids", "id", "ids") && !has("from", "start", "starttime") ? ("delete_clips", ["ripple": true]) : ("delete_range", [:])
        case "subclip", "subclipped":
            // Seconds of the file.
            for (a, b) in [("start", "in"), ("starttime", "in"), ("tstart", "in"), ("end", "out"), ("endtime", "out"), ("tend", "out")] { if let k = given.keys.first(where: { Easing.key($0) == a }) { given[b] = given.removeValue(forKey: k) } }
            return ("trim", [:])
        default: return nil
        }
    }

    /// "disable_effect", "turn_off_all_effects", "bypass_glow": an effect goes off and on as a clip does, and stays where it is.
    private static func switched(_ word: String, _ given: [String: JSON]) -> (String, [String: JSON])? {
        var w = Op.words(word).filter { !["all", "the"].contains($0) }
        guard let verb = w.first else { return nil }
        let to: JSON
        switch verb {
        case "disable", "deactivate", "bypass", "hide": to = false
        case "enable", "activate", "reenable", "unhide": to = true
        case "toggle": to = "toggle"
        case "turn", "switch":
            guard let i = w.firstIndex(where: { ["off", "on"].contains($0) }) else { return nil }
            to = .bool(w.remove(at: i) == "on")
        default: return nil
        }
        let name = w.dropFirst().joined(separator: " "), all = ["effects", "filters"].contains(name)
        // "disable_audio" {"clip": "c2"} leaves the picture.
        if let on = to.bool {
            if sounds.contains(name) { return ("set", ["muted": .bool(!on)]) }
            if things.contains(name), !["layer", "layers"].contains(name) { return ("set", ["enabled": to]) }
        }
        guard all || ["effect", "filter", "fx"].contains(name) || Words.known(name, [.filter, .audio]) != nil else { return nil }
        let isNamed = given.keys.contains { Op.find("set_effect")?.arg($0)?.name == "effect" }, isSaid = given.contains { ["enabled", "on", "active", "visible"].contains(Easing.key($0.key)) && $0.value.bool != nil }
        return ("set_effect", (isSaid ? [:] : ["enabled": to]).merging(isNamed || ["effect", "filter", "fx"].contains(name) ? [:] : ["effect": .string(all ? "all" : name)]) { a, _ in a })
    }

    /// "trim_clips", "delete_items", "scale_layer": the same as for one clip, whatever clips are called elsewhere. (A layer can be a lane as well,
    /// and a segment a stretch of time.)
    private static func several(_ word: String, _ given: inout [String: JSON]) -> (String, [String: JSON])? {
        var w = Op.words(word)
        let named = given.keys.contains { Op.find("get_clip")?.arg($0)?.name == "clip" }, timed = given.keys.contains { ["from", "start", "starttime"].contains(Easing.key($0)) }
        guard w.count > 1, let last = w.popLast() else { return nil }
        guard ["clip", "clips", "item", "items", "element", "elements"].contains(last) || named && (["layer", "layers"].contains(last) || !timed && ["segment", "segments"].contains(last)) else { return thing(last, w, named, &given) }
        let verb = w.joined()
        // "get_items" without one of them means the whole timeline.
        if ["get", "list", "read", "show", "describe", "inspect", "view"].contains(verb), !named { return built(w.joined(separator: "_") + "_clips", &given) }
        if let op = Op.find(verb + "clip") ?? Op.find(verb + "clips") { return (op.name, [:]) }
        if let r = known(verb + "clip", &given) ?? known(verb, &given) { return r }
        // What can be done without naming a clip is something else: "list", "extract".
        if let op = Op.find(verb), op.args.contains(where: { $0.name == "clip" && $0.required }) || op.name == "show" { return (op.name, [:]) }
        return built(w.joined(separator: "_") + "_clip", &given) ?? (["color", "align"].contains(verb) ? valued(verb, &given) : nil)
    }

    /// What there is on a timeline, by what it shows or sounds like.
    static let things: Set<String> = ["video", "videos", "footage", "shot", "shots", "scene", "scenes", "image", "images", "picture", "pictures", "photo", "photos", "text", "texts", "title", "titles", "caption", "captions", "subtitle", "subtitles", "shape", "shapes",
                                      "overlay", "overlays", "logo", "watermark", "layer", "layers"], sounds: Set<String> = ["music", "song", "audio", "sound", "voiceover", "narration"]

    /// "split_video", "rotate_image", "move_text": what is done to a clip is done to it, and no transition of that name is meant. (What makes it, shows it,
    /// takes it away or puts another file in its place has words of its own.)
    private static func thing(_ last: String, _ w: [String], _ named: Bool, _ given: inout [String: JSON]) -> (String, [String: JSON])? {
        var g = given, same = given
        let isSound = sounds.contains(last), word = w.joined(separator: "_") + "_clip"
        // (A color overlay is an effect.)
        guard isSound ? w != ["align"] : things.contains(last) && (w, last) != (["color"], "overlay") else { return nil }
        // (Letters have a size of their own.)
        if w == ["resize"], sorts[0].words.contains(last) { return valued("size", &given) }
        // "mute_layer" {"layer": 2} is about a lane, and "change_text" about a property.
        if !named && ["layer", "layers"].contains(last) || last == "text", let r = built(w.joined(separator: "_") + "_" + last, &same), r.0 == "set_lane" || r.0 == "set" { return nil }
        if let r = several(word, &g), ["split", "trim", "move", "duplicate", "set", "reverse", "animate", "apply_motion", "freeze_frame", "update_project"].contains(r.0) {
            // "change_music" {"file": "…"} is another file, and "split_audio" can take the sound off its picture.
            func isFile(_ k: String, _ v: JSON) -> Bool { ["media", "file", "path", "source", "src", "url", "replacement"].contains(Easing.key(k)) || v.text?.range(of: #"\.[A-Za-z0-9]{2,4}$"#, options: .regularExpression) != nil }
            if r.0 == "set", !sorts[0].words.contains(last), given.contains(where: isFile) { return nil }
            if r.0 == "split", isSound, Stretch(given) == nil, !given.keys.contains(where: { ["at", "time", "times", "position", "splittime", "splitat"].contains(Easing.key($0)) }) { return nil }
            given = g
            return r
        }
        return named && !isSound && library(w.joined(separator: "_") + "_" + last, given) == nil ? library(word, given) : nil
    }

    /// "rotate" {"degrees": 90}, "set_scale" {"value": 50}: the value of what the verb is about. With two of them it goes from one to the other.
    private static func valued(_ name: String, _ given: inout [String: JSON]) -> (String, [String: JSON]) {
        func key(_ names: String...) -> String? { given.keys.sorted().first { names.contains(Easing.key($0)) } }
        guard key(Easing.key(name)) == nil else { return ("set", [:]) }
        // "resize_video" {"width": 1280, "height": 720} without a clip is about all of it.
        if ["scale", "size"].contains(name), key("width") != nil, key("height") != nil, !given.contains(where: { Op.find("get_clip")?.arg($0.key)?.name == "clip" || Finder.isClip($0.key) || Finder.ids($0.value) != nil }) { return ("update_project", [:]) }
        // (Beside a value both are times.)
        let value = key("value", "amount", "level", "percent", "percentage", "factor", "rate", "multiplier", "degrees", "degree", "deg", "new", "newvalue")
        if !["name", "text"].contains(name), value == nil, key("from") != nil, key("to") != nil { return ("animate", ["property": .string(name)]) }
        if name == "crop", let r = known(name, &given) { return r }
        if name == "rotation", let k = key("by"), let v = given.removeValue(forKey: k)?.text { return ("set", [name: .string("+=" + v)]) }
        // (150 is no factor but percent. A text of 1.5 times its size is a scale as well.)
        if ["scale", "size"].contains(name), let k = key("factor", "multiplier", "ratio"), let n = given[k].flatMap(Read.number) { given[k] = nil; return ("set", ["scale": .string("\((n.unit == "%" || abs(n.value) > 10 ? n.value : n.value * 100).tidy.short)%")]) }
        // "set_scale" {"x": 50, "y": 80}: no place in the picture.
        if ["scale", "anchor"].contains(name) { for (side, k) in [("x", key("x")), ("y", key("y"))] { if let k, let v = given.removeValue(forKey: k) { given["\(name).\(side)"] = v } } }
        if name == "volume", let k = key("db", "decibel", "decibels"), let v = given.removeValue(forKey: k)?.text { return ("set", [name: .string(v + " dB")]) }
        guard let k = value ?? key("to", "place", "location") else { return ("set", [:]) }
        return ("set", [name: given.removeValue(forKey: k) ?? .null])
    }

    /// A lower third has two lines: who somebody is and what they do. The second is a "title" for many.
    private static func third(_ given: inout [String: JSON]) -> (String, [String: JSON]) {
        func take(_ names: Set<String>) -> JSON? { given.keys.first { names.contains(Easing.key($0)) }.flatMap { given.removeValue(forKey: $0) } }
        if let role = given.first(where: { Easing.key($0.key) == "title" })?.value, role.text.map({ Words.title($0) == nil }) ?? false {
            _ = take(["title"])
            let who = take(["name", "person", "speaker", "text", "headline", "line1"])
            given["texts"] = .array([who, role, who == nil ? take(["subtitle", "role", "description", "line2", "job"]) : nil].compactMap { $0 })
        }
        return ("add_title", ["title": "Lower Third"])
    }

    // MARK: What is to go

    /// What the words say about the clip that is to go: "remove_text" is about a text.
    private static let sorts: [(words: Set<String>, one: String, many: String, fits: (Clip, Comp) -> Bool)] = [
        (["text", "texts", "title", "titles", "caption", "captions", "subtitle", "subtitles"], "a text", "texts", { k, c in k.kind == .text || !Titles.parts(k.id, c).isEmpty }),
        (["music", "song", "songs", "audio", "sound", "sounds", "soundtrack", "voiceover", "narration"], "a sound", "sounds", { k, _ in k.kind == .audio }),
        (["image", "images", "picture", "pictures", "photo", "photos"], "an image", "images", { k, _ in k.kind == .image }),
        (["shape", "shapes"], "a shape", "shapes", { k, _ in k.kind == .shape }),
        (["video", "videos", "footage"], "a video", "videos", { k, _ in k.kind == .video || k.kind == .comp }),
        (["overlay", "overlays", "logo", "watermark", "sticker", "emoji"], "something over the main lane", "clips over the main lane", { k, _ in k.lane > 0 }),
    ]
    /// Arguments that say which one it is, beside the words of the sorts, and those with the number of a lane.
    private static let names: Set<String> = ["name", "id", "content", "label", "words", "file", "filename", "media", "path", "layer", "track", "lane"], rows: Set<String> = ["layer", "track", "lane"]

    /// "remove_audio" can be about the sound of a video as well as about a clip that is one; "remove_music" can't.
    private static func hasSound(_ word: String) -> Bool {
        let w = Set(Op.words(word))
        return !w.isDisjoint(with: ["audio", "sound", "sounds", "removeaudio", "removesound", "deleteaudio", "stripaudio"]) && !w.contains("background")
    }

    /// The first clip of the kind that such a name says, for its example.
    static func one(_ word: String, _ c: Comp) -> ID? {
        let w = Op.words(word)
        return sorts.first { !$0.words.isDisjoint(with: w) }.flatMap { s in c.clips.filter { s.fits($0, c) }.min { $0.start < $1.start }?.id }
    }

    /// "move_text" and "mute_music" without a clip are about the only one there is, "hide_captions" about all of them. Else it is asked which one is meant:
    /// the usual example has any clip in it, and sent as it stood it moved the video. {"old": "morning", "new": "evening"} is found by its words.
    private static func about(_ word: String, _ o: Op) -> Op {
        // ("set_text_position" is about a text as well, but what is new isn't its words.)
        let w = Op.words(word), last = ([w.last ?? ""] + w.dropFirst() + w.prefix(1)).first { k in sorts.contains { $0.words.contains(k) } } ?? "", isWhole = last == w.last || w.last == "content"
        let isNew = isWhole && ["set", "change", "update", "edit", "modify", "replace"].contains(w.first ?? "")
        // (A new name can be for the project as well.)
        guard w.count > 1, w[0] != "rename", let sort = sorts.first(where: { $0.words.contains(last) }), ["set", "move", "trim", "split", "duplicate", "reverse", "animate", "apply_motion", "freeze_frame", "add_effect", "set_effect", "remove_effect", "style"].contains(o.name), !["split", "trim"].contains(o.name) || sort.one != "a video" else { return o }
        let isText = sort.one == "a text", isCaption = last.hasPrefix("caption") || last.hasPrefix("subtitle"), isLoud = hasSound(word) && ["set", "add_effect"].contains(o.name)
        let kind = isCaption ? "caption" : isLoud ? "clip with sound" : sort.many.hasPrefix("clips") ? "clip over the main lane" : String(sort.many.dropLast()), many = kind.replacingOccurrences(of: "clip ", with: "clips ") + (kind.contains(" ") ? "" : "s")
        var out = Op(o.name, o.group, o.use, o.about, o.args, aliases: o.aliases, order: o.order, example: o.example, reading: { given, rest in
            func ask() { if given["clip"] == nil, !rest.keys.contains(where: { o.meant($0, given: given)?.name == "clip" }) { given["clip"] = "?" } }
            // ("trim" without a clip is about the whole video, and what `set` is given can be about the project.)
            if o.name != "set" { ask() }
            do { try o.reading?(&given, &rest) } catch let d as Detour {
                // (Another command has to look for the clip as well.)
                var args = d.args
                if args["clip"] == "?" { args["clip"] = nil }
                if let steps = args["ops"]?.array { args["ops"] = .array(steps.map { $0["clip"] == "?" ? .object(($0.object ?? [:]).filter { $0.key != "clip" }.merging(["op": .string(word)]) { $1 }) : $0 }) }
                throw Detour(op: about(word, d.op), args: args, note: d.note)
            }
            ask()
            guard isText, isNew, o.name == "set" else { return }
            // (Numbers beside a “text” are times.)
            let isTimed = rest["text"] != nil && ["from", "to"].contains { rest[$0].flatMap(Read.number) != nil }
            func take(_ names: Set<String>) -> JSON? { rest.keys.sorted().first { names.contains(Easing.key($0)) && !(isTimed && ["from", "to"].contains($0)) }.flatMap { rest.removeValue(forKey: $0) } }
            let new = take(["to", "new", "newtext", "with", "replacewith", "replace", "replacement"]), old = take(["from", "old", "oldtext", "find", "search"]) ?? (new == nil ? nil : rest["text"])
            if let new { rest["text"] = new }
            rest["was"] = old
        }, run: { call in
            let f = try call.finder(try call.project()), c = f.comp, isOpen = call["clip"]?.text == "?", was = call.takeRest { $0 == "was" }.first?.value.text
            guard isOpen || was != nil else { return try o.run(call) }
            func fits(_ k: Clip) -> Bool { isCaption ? k.notes == Structure.note : isText ? k.kind == .text : k.kind == .shape ? sort.fits(k, c) && Titles.parts(k.id, c).isEmpty : sort.fits(k, c) || isLoud && k.kind == .video && f.project.item(k.media)?.hasAudio ?? false }
            func way(_ k: [Clip], _ more: [String: JSON] = [:], _ note: String = "") -> Detour? { call.handed(to: o.name, without: "?", more.merging(["clip": .string(k.map(\.id).joined(separator: ", "))]) { a, _ in a }, note) }
            func says(_ k: [Clip], _ more: [String: JSON] = [:]) -> String { way(k, more).map { "For \(Finder.some(k, 4)): \(Show.call(o.name, .object($0.args)))." } ?? "" }
            let all = isOpen ? c.clips.filter(fits).sorted { $0.start < $1.start } : try f.clips(call["clip"] ?? "?")
            if all.isEmpty { throw CommandError("There are no \(many) on the timeline. \(f.roster())") }
            if let was, let new = call.takeRest({ Easing.key($0) == "text" }).first?.value.text {
                func text(_ k: Clip) -> String { k.prop("text").value.text }
                func made(_ k: Clip) -> JSON { .string(Easing.key(text(k)) == Easing.key(was) ? new : text(k).replacingOccurrences(of: was, with: new, options: .caseInsensitive)) }
                let has = all.filter { $0.kind == .text && (Easing.key(text($0)) == Easing.key(was) || text($0).range(of: was, options: .caseInsensitive) != nil) }
                guard has.count == 1, let d = way(has, ["text": made(has[0])], isOpen ? "“\(was)” is in \(has[0].label), so that text was taken." : "") else {
                    throw CommandError(has.isEmpty ? "No text says “\(was)”. The words are: \(all.filter { $0.kind == .text }.prefix(8).map { "\($0.id) “\(text($0))”" }.joined(separator: ", "))." : "“\(was)” is in \(has.count) texts. \(has.prefix(3).map { says([$0], ["text": made($0)]) }.joined(separator: " "))")
                }
                throw d
            }
            // {"text": "Hello", "to": 3}: which one it is, unless new words are what is sent.
            if !(isNew && isText), let x = call.takeRest({ k in let n = Set(Op.words(k)); return !n.isEmpty && n.isSubset(of: sort.words.union(["name", "content", "label", "words"])) && (isWhole || !n.isSubset(of: [w.last ?? ""])) }).first, let d = way(try f.clips(x.value), [:], "“\(x.name)” was taken as “clip”.") { throw d }
            // (New words are for one line of a title, not for each of them.)
            let isLine = isNew && isText && call.rest.contains { ["text", "title", "content", "words", "headline"].contains(Easing.key($0.key)) && $0.value.array == nil }, titles = Titles.each(all, c), each = titles.map { t in isLine ? Titles.main(t.title).map { m in t.named.filter { $0.id == m.id } } ?? t.named : t.named }
            let note = each.count == 1 ? "No “clip” was named, so \(titles[0].title.isEmpty ? Finder.some(all) : Titles.grouped(titles[0].title, c).map(\.name).joined()) was taken: there is no other \(kind)." : "No “clip” was named, so this is about \(each.count == 2 ? "both" : "all \(each.count)") \(many)."
            guard each.count == 1 || last.hasSuffix("s"), let d = way(all, isLine && all.count > 1 && each.count == 1 ? ["clip": "title"] : [:], note) else {
                let forAll = ["move", "trim", "split", "duplicate", "freeze_frame"].contains(o.name) || isNew && isText ? "" : " " + says(all).replacingOccurrences(of: #"^For .*?: (?=\w+ \{)"#, with: "For all of them: ", options: .regularExpression)
                throw CommandError("\(o.name) needs “clip”: which of the \(each.count) \(many) is meant\(each.count > 2 ? ": \(Finder.some(all, 8))" : "").\(each.prefix(each.count > 2 ? 1 : 2).map { " " + says($0) }.joined())\(forAll)")
            }
            throw d
        })
        out.said = word
        return out
    }

    /// Words of a name that don't say what is changed, and what says when or where the clip itself is.
    private static let plain: Set<String> = ["set", "change", "adjust", "update", "modify", "edit", "transform", "transformclip", "increase", "decrease", "make", "style", "styletext", "settextstyle", "clip", "clips", "item", "items", "element", "elements", "object", "objects", "the", "a", "of",
                                             "property", "properties", "attribute", "attributes", "params", "parameters", "value", "values"],
        places: Set<String> = ["start", "end", "in", "out", "point", "time", "times", "timing", "duration", "length", "content", "words", "label", "lane", "track"]

    /// The kind of clip in a name, as “clip” takes it: "remove_text" is about the texts.
    private static func kind(_ word: String) -> String? {
        let w = Op.words(word)
        if w.contains(where: { $0.hasPrefix("caption") || $0.hasPrefix("subtitle") }) { return "captions" }
        if w.contains(where: ["music", "song", "songs", "soundtrack"].contains) { return "music" }
        return sorts.first { !$0.words.isDisjoint(with: w) }.map { $0.many.hasPrefix("clips") ? "overlays" : $0.many }
    }

    /// When something is to be so: {"start": 1, "end": 3}, {"in": 1, "out": 3}, {"at": 1, "duration": 2}, or {"duration": 3} from the start of the clip on.
    private static func when(_ rest: [String: JSON], _ at: JSON?) -> (part: Stretch?, long: Double?, names: [String]) {
        let sides = ["in": "start", "inpoint": "start", "out": "end", "outpoint": "end"], long = rest.first { ["duration", "length"].contains(Easing.key($0.key)) }
        // ("from": "c2" is a clip.)
        let names = rest.keys.filter { !(rest[$0]?.text.map(Stretch.isID) ?? false) && (Stretch.isEnd($0) || sides[Easing.key($0)] != nil || long != nil && ["duration", "length", "at", "time"].contains(Easing.key($0))) }
        var o: [String: JSON] = [:]
        if long != nil, let at { o["at"] = at }
        for k in names { o[sides[Easing.key(k)] ?? k] = rest[k] }
        return (Stretch(o), long.flatMap { TimeText.read($0.value, rate: FrameRate(30), length: 1) }.flatMap { $0 > 0 ? $0 : nil }, names)
    }

    /// "mute", "set_volume", "slow_motion": a clip is so from its start to its end. A stretch of time beside such a word is no new place for the clip, as it is
    /// beside `set`: then it was cut down to that, and the rest of it was gone. For a part of it there are other calls.
    private static func lasting(_ word: String, _ o: Op) -> Op {
        let w = Op.words(word), last = w.last { !plain.contains($0) && !things.contains($0) && !sounds.contains($0) }, isFade = Easing.key(word).contains("fade")
        guard let last, isFade || !places.contains(last) else { return o }
        let kind = hasSound(word) ? nil : kind(word), isMany = w.contains { k in k.hasSuffix("s") && sorts.contains { $0.words.contains(k) } }
        var out = Op(o.name, o.group, o.use, o.about, o.args, aliases: o.aliases, order: o.order, example: o.example, reading: { given, rest in
            try o.reading?(&given, &rest)
            // (What is there at that time only the project knows.)
            if given["clip"] == nil, case let t = when(rest, given["at"]).names, !t.isEmpty, !rest.keys.contains(where: { !t.contains($0) && o.meant($0, given: given)?.name == "clip" }) { given["clip"] = "?" }
        }, run: { call in
            let t = when(call.rest, call.asked["at"]), isOpen = call["clip"]?.text == "?"
            var what = call.rest.filter { !t.names.contains($0.key) && Missing.says($0.value, $0.key) }.merging(try call.settings("set")) { $1 }
            // ("set_position" {"start": 3} is about the timeline.)
            if t.names.isEmpty || what.isEmpty && last == "position" { return try o.run(call) }
            // {"text": "Hello"}: which one it is.
            if isOpen, kind != nil, w[0] != "rename", call.rest.keys.contains(where: { k in let n = Set(Op.words(k)); return !n.isEmpty && n.isSubset(of: sorts.reduce(["name", "content", "label", "words"]) { $0.union($1.words) }) }) {
                do { return try o.run(call) } catch let d as Detour where d.op.name == o.name { throw Detour(op: lasting(word, d.op), args: d.args, note: d.note) }
            }
            _ = call.takeRest()
            if t.long != nil { call.forget("at") }
            // ("track": 2 is what is on it.)
            let row = isOpen ? what.first { rows.contains(Easing.key($0.key)) && Read.number($0.value) != nil } : nil, whose = row.flatMap { Read.number($0.value) }.map { "lane \(Int($0.value))" } ?? kind
            if let row { what[row.key] = nil }
            call.put(.object(what), as: "set")
            if what.isEmpty { return try Editing.set(call) }
            let p = try call.project(), f = try call.finder(p), isLock = what.keys.contains { ["locked", "lock"].contains(Easing.key($0)) }
            let all = try isOpen ? whose.map { try f.clips(.string($0)) } ?? f.comp.clips.filter { !Carrier.isOne($0) } : f.clips(), named = isLock ? all : try f.unlocked(all), c = f.comp, e = c.frame
            let start = named.map(\.start).min() ?? 0, end = named.map(\.end).max() ?? 0
            var (from, to) = try t.part.map { try Editing.times($0, start, end, isOne: !isOpen && named.count == 1, f) } ?? (start, end)
            func long(_ s: String) -> Double? { what.first { Easing.key($0.key) == s }.flatMap { Read.number($0.value)?.value } }
            // (A fade that is told only one end of is as long as it is said.)
            let before = t.long ?? (isFade ? long("fadeout") : nil), after = t.long ?? (isFade && long("fadeout") == nil ? long("fadein") : nil)
            if t.part?.to == nil { to = after.map { from + $0 } ?? to } else if t.part?.from == nil { from = before.map { to - $0 } ?? from }
            func ids(_ k: [Clip]) -> JSON { .string(k.map(\.id).joined(separator: ", ")) }
            func span(_ k: [Clip]) -> String { Show.span(max(from, k.map(\.start).min() ?? from), min(to, k.map(\.end).max() ?? to)) }
            func whole(_ k: [Clip], _ what: [String: JSON]) -> String { Show.call("set", .object((call.ref.map { ["project": .string($0)] } ?? [:]).merging(["clip": k.count > 1 && !isOpen ? call["clip"] ?? ids(k) : ids(k), "set": .object(what)]) { $1 })) }
            let there = named.filter { $0.start < to - e && $0.end > from + e }
            guard to > from + e / 2 else { throw CommandError("“\(word)” got a stretch of time that ends before it begins, so nothing was changed.") }
            /// The project with that done to all of these. nil when they are like that already.
            func tried(_ k: [Clip]) throws -> Project? {
                let told = call.warnings
                defer { call.hush(to: told); call.limited = false }
                var q = p
                return try Setter(call: call, comp: c.id).apply(what.map { ($0.key, $0.value) }, to: k.map(\.id), in: &q).isEmpty ? nil : q
            }
            if there.isEmpty {
                let it = named.count == 1 ? "it" : "them", can = named.count == 1 ? try tried(named) != nil : ((try? tried(named)) ?? nil) != nil
                throw CommandError("Nothing was changed: \(named.count == 1 ? "\(named[0].label) runs from \(Show.time(start)) to \(Show.time(end)), and nothing of it" : "none of \(Finder.some(named, 6))") is in \(Show.span(from, to)).\(isOpen || !can ? "" : " For all of \(it): \(whole(named, what)).")")
            }
            // (Of several, those that can have it. How long a fade gets is only told further down, so one that is there already says nothing.)
            let isLong = isFade && what.keys.contains { ["fadein", "fadeout"].contains(Easing.key($0)) }
            func can(_ k: Clip) -> Bool { do { return try tried([k]) != nil || isLong } catch { return false } }
            let new = there.count == 1 ? try tried(there) : nil, able = there.count == 1 ? (new == nil && !isLong ? [] : there) : there.filter(can)
            if able.isEmpty { call.put(ids(there), as: "clip"); return try Editing.set(call) }
            // (Twice as fast it lasts 3 seconds: that says what comes of it.)
            if t.part == nil, let l = t.long, let k = new?.comp(c.id)?.clip(there[0].id), abs(k.duration - l) < 2 * e { (from, to) = (start, end) }
            func run(_ k: [Clip], _ what: [String: JSON]) throws -> CommandResult {
                if isOpen || k.count < named.count {
                    call.warn(isOpen ? "No “clip” was named, so \(Finder.some(k, 8)) \(k.count == 1 ? "was" : "were") taken: nothing else in \(span(k)) can be meant." : "Of what was named only \(Finder.some(k, 8)) \(k.count == 1 ? "is" : "are") in \(Show.span(from, to)) and can have that.")
                    call.put(ids(k), as: "clip")
                }
                call.put(.object(what), as: "set")
                return try Editing.set(call)
            }
            let each = Titles.each(able, c).map(\.named), needs = "“\(word)” needs “clip”: which one is meant."
            if isLong {
                let ways = each.prefix(3).map { fading($0[0], from, to, what, word, t.part, e) }
                if ways.count == 1, let now = ways[0].now { return try run(each[0], now) }
                throw CommandError((ways.count == 1 ? "" : needs + " ") + zip(each, ways).map { k, x in x.now.map { "For \(k[0].label): \(whole(k, $0))." } ?? x.say }.joined(separator: " "))
            }
            let isSilent = what.keys.contains { Easing.key($0) == "muted" }, groups = !isOpen || isMany || each.count == 1 ? [able] : (isSilent ? [able] : []) + each.prefix(isSilent ? 2 : 3)
            if groups.count == 1, able.allSatisfy({ $0.start > from - e && $0.end < to + e }) { return try run(able, what) }
            let head = groups.count > 1 ? needs : able.count == 1 ? "“\(word)” is for a whole clip, and \(able[0].label) runs from \(Show.time(able[0].start)) to \(Show.time(able[0].end)), so nothing was changed." : "“\(word)” is for whole clips, and \(able.count > 4 ? "not all of these are" : "\(Finder.some(able)) aren't all") in \(Show.span(from, to)), so nothing was changed."
            let ways = groups.map { "For only \(span($0)) of \(groups.count > 1 ? Finder.some($0, 4) : able.count == 1 ? "it" : "them"): \(Editing.piece($0, from, to, ["op": "set", "set": .object(what)], call, e))." }
            throw CommandError("\(head) \(ways.joined(separator: " "))\(isOpen ? "" : " For all of \(able.count == 1 ? "it" : "them"): \(whole(able, what)).")")
        })
        out.said = word
        return out
    }

    /// A fade over a stretch of time is as long as that, where the clip begins or ends there. Elsewhere it has to be said what becomes of the rest.
    private static func fading(_ k: Clip, _ from: Double, _ to: Double, _ what: [String: JSON], _ word: String, _ part: Stretch?, _ e: Double) -> (now: [String: JSON]?, say: String) {
        func key(_ s: String) -> String? { what.keys.first { Easing.key($0) == s } }
        func call(_ op: String, _ more: [String: JSON]) -> String { Show.call(op, .object(more.merging(["clip": .string(k.id)]) { $1 })) }
        let a = key("fadein"), b = key("fadeout"), long = JSON.number((min(to, k.end) - max(from, k.start)).tidy), atStart = from < k.start + e, atEnd = to > k.end - e
        // (Words have no sound: they fade themselves.)
        let isHeard = k.spec("volume") != nil, loud = JSON.number(k.prop(isHeard ? "volume" : "opacity").value.number)
        if atStart && atEnd { return (what, "") }
        if a == nil || b == nil, let own = b != nil && atEnd ? b : a != nil && atStart ? a : nil { return (what.merging([own: long]) { $1 }, "") }
        // ("fade_audio": 1 to 2 can be how long it takes at each end.)
        if a == nil, !["fadeout", "out"].contains(where: Easing.key(word).contains) {
            if atStart { return (nil, "\(k.label) begins there and goes on. To fade it in over that time: \(call("set", ["set": ["fadeIn": long]])). To fade it out over its last \(Show.seconds(to - from)): \(call("set", ["set": ["fadeOut": long]])).") }
            if let x = part?.from.flatMap(Read.number)?.value, let y = part?.to.flatMap(Read.number)?.value, x > 0, x + y < k.duration { return (nil, "\(k.label) goes on after \(Show.time(to)). To fade it in over \(Show.seconds(x)) and out over \(Show.seconds(y)): \(call("set", ["set": ["fadeIn": .number(x), "fadeOut": .number(y)]])). To let it end at \(Show.time(to)) and fade out there: \(call("trim", ["end": .number(to.tidy), "fadeOut": long])).") }
        }
        let silent: [String: JSON] = ["property": isHeard ? "volume" : "opacity", "from": b == nil ? 0 : loud, "to": b == nil ? loud : 0, "start": .number((max(from, k.start) - k.start).tidy), "end": .number((min(to, k.end) - k.start).tidy)]
        if a != nil, b != nil { return (nil, "\(k.label) runs from \(Show.time(k.start)) to \(Show.time(k.end)), so nothing was changed. To let it play only in \(Show.span(from, to)), with both fades: \(call("trim", what.merging(["start": .number(from.tidy), "end": .number(to.tidy)]) { $1 })). To fade it at its own ends: \(call("set", ["set": .object(what)])).") }
        return b != nil ? (nil, "\(k.label) goes on after \(Show.time(to)), so nothing was changed. To let it end there with that fade: \(call("trim", ["end": .number(to.tidy), "fadeOut": long])). To let it go on \(isHeard ? "without a sound" : "unseen"): \(call("animate", silent)).")
            : (nil, "\(k.label) begins before \(Show.time(from)), so nothing was changed. To let it begin there with that fade: \(call("trim", ["start": .number(from.tidy), "fadeIn": long])). To let it be \(isHeard ? "silent" : "unseen") until then: \(call("animate", silent)).")
    }

    /// (“Delete Text” is a motion as well. Who sends delete_text wants the text gone.)
    private static func gone(_ word: String, _ given: inout [String: JSON]) -> (String, [String: JSON])? {
        let w = Op.words(word)
        guard w.count > 1, ["remove", "delete", "clear", "erase", "empty"].contains(w[0]) else { return nil }
        if let r = built(word, &given) { return r }
        // "remove_glow", "clear_look". “Remove Noise” is an effect itself.
        guard library(word, given) == nil, advice(word) == nil, case let name = w.dropFirst().joined(separator: " ") else { return nil }
        if ["look", "looks", "grade", "colorgrade", "lut"].contains(Easing.key(name)) { return ("remove_effect", ["effect": "chimeraFX"]) }
        return Words.known(name, [.filter, .audio]) == nil ? nil : ("remove_effect", ["effect": .string(name)])
    }

    /// {"op": "delete", "text": "Hello"} says the same as delete_text. (What is said beside a clip `Editing.delete` compares with it.)
    static func taking(_ o: [String: JSON], _ op: Op) -> Op {
        if o.keys.contains(where: Finder.isClip) { return op }
        return o.keys.sorted().first { k in sorts.contains { $0.words.contains(Easing.key(k)) } }.map { taking($0, op) } ?? op
    }

    /// delete_clips for "remove_text" and "delete_music": the name says what is to go. A clip that is something else stays, and which one is meant is asked, not guessed.
    private static func taking(_ word: String, _ o: Op) -> Op {
        let own = hasSound(word), w = Set(Op.words(word) + (own ? ["audio"] : [])), sort = sorts.filter { !w.isDisjoint(with: $0.words) }, all = !w.isDisjoint(with: ["all", "everything", "timeline", "project"])
        guard let main = sort.first ?? (all || !w.isDisjoint(with: rows) ? ([], "a clip", "clips", { _, _ in true }) : nil) else { return o }
        // ("remove_video_overlay" is about a video, but not about one on the main lane. A text is one wherever it is.)
        func fits(_ k: Clip, _ c: Comp) -> Bool { main.fits(k, c) && (main.one == "a text" || sort.allSatisfy { $0.fits(k, c) }) }
        // Beside a stretch of time the name says what goes from it. (“Remove video” means all that is there.)
        let part: String? = own || !w.isDisjoint(with: rows) ? "?" : sort.allSatisfy { $0.one == "a video" } ? nil : main.one != "a text" && sort.contains { $0.many.hasPrefix("clips") } ? "?" : kind(word)
        var out = Op(o.name, o.group, o.use, o.about, o.args, aliases: o.aliases, order: o.order, example: o.example, reading: { given, rest in
            // (The number of a layer isn't that of a lane for everybody, so what lies there is told first.)
            let row = given["clip"] == nil ? rest.filter { ["layer", "track"].contains(Easing.key($0.key)) && Read.number($0.value) != nil } : [:]
            for k in row.keys { rest[k] = nil }
            if let part, given["clip"] == nil, let s = when(rest, nil).part, !rest.keys.contains(where: { !s.names.contains($0) && (Editing.marks.contains(Easing.key($0)) || o.meant($0, given: given)?.name == "clip") }) { given["clip"] = .string(part) }
            try o.reading?(&given, &rest)
            rest.merge(row) { a, _ in a }
            // (Which one it can be only the project knows.)
            if given["clip"] == nil, !rest.keys.contains(where: { o.meant($0, given: given)?.name == "clip" }) { given["clip"] = "?" }
        }, run: { call in
            let p = try call.project(), open = call["clip"]?.text == "?", f = try (open ? call : call.but("clip", call["clip"] ?? "?")).finder(p)
            func names(_ k: [Clip], _ c: Comp) -> String { let all = Titles.grouped(Titles.whole(k, c), c).map(\.name); return Read.list(all.count > 8 ? all.prefix(7) + ["\(all.count - 7) more"] : all) }
            func way(_ k: [Clip], _ c: Comp, _ what: String? = nil) -> String {
                let ids = Titles.each(k, c).map { ($0.named.first { $0.kind == .text } ?? $0.named[0]).id }
                return "To take out \(what ?? names(k, c)): \(Show.call(o.name, ["clip": .string(ids.joined(separator: ", "))]))."
            }
            func mute(_ k: [Clip]) -> String { "To silence \(Finder.some(k, 4)): \(Show.call("set", ["clip": .string(k.map(\.id).joined(separator: ", ")), "set": ["muted": true]]))." }
            func sounds(_ k: Clip) -> Bool { k.kind == .video && !k.muted && p.item(k.media)?.hasAudio ?? false }
            func says(_ k: String) -> Bool { let w = Set(Op.words(k)); return !w.isEmpty && w.isSubset(of: sorts.reduce(Habits.names) { $0.union($1.words) }) }
            // Who says what stays means all the others. (Of a sound it is asked: it can be a clip or in a video.)
            let but = try call["except"].map { Titles.whole(try f.clips($0), f.comp) } ?? [], stay = Set(but.map(\.id)), loud = own ? f.comp.clips.filter { sounds($0) && !stay.contains($0.id) } : []
            if open, !but.isEmpty {
                let row = call.takeRest { rows.contains(Easing.key($0)) }.lazy.compactMap { Read.number($0.value) }.first.map { Int($0.value) }, what = row.map { "clips on \(Show.lane($0))" } ?? main.many
                let go = try (row.map { try f.clips(.string("lane \($0)")) } ?? f.comp.clips.filter { fits($0, f.comp) }).filter { !stay.contains($0.id) }
                if go.isEmpty { throw CommandError("Nothing was deleted: there are no \(what)\(row != nil || but.contains { fits($0, f.comp) } ? " but \(Finder.some(but))" : " on the timeline").\(loud.isEmpty ? "" : " " + mute(loud))") }
                if loud.isEmpty, let d = call.handed(to: o.name, without: "?", ["clip": sort.isEmpty && row == nil ? "all" : .string(go.map(\.id).joined(separator: ", "))], "This was read as all \(what) but \(Finder.some(but)).") { throw d }
            }
            if open, let x = call.takeRest(says).first {
                // "track": 1 is a lane.
                if rows.contains(Easing.key(x.name)), let n = Read.number(x.value) {
                    let there = try f.clips(.string("lane \(Int(n.value))"))
                    throw CommandError("On \(Show.lane(Int(n.value))) \(there.count == 1 ? "is" : "are") \(Finder.some(there)). To take out all of that lane: \(Show.call(o.name, ["clip": .string("lane \(Int(n.value))")])).")
                }
                if let d = call.handed(to: o.name, without: x.name, ["clip": x.value], "“\(x.name)” was taken as “clip”.") { throw Detour(op: taking(word, o), args: d.args, note: d.note) }
            }
            // (Silence in that time is asked for, wherever the sound is.)
            if open, own, !when(call.rest, nil).names.isEmpty, let d = call.handed(to: "set", without: "ripple", ["set": ["muted": true]], "") { throw Detour(op: lasting(word, d.op), args: d.args, note: "") }
            if open, sort.isEmpty { throw CommandError(all ? "To take everything off the timeline: \(Show.call(o.name, ["clip": "all"])). The files stay in the project." : "delete_clips needs “clip”: which one is to go. \(f.roster())") }
            // ("reset_all" with a clip: what is reset is still there, and what is cleared can be the clip or what is on it.)
            if !open, sort.isEmpty, all, let clip = call["clip"], w.contains("reset") || !w.isDisjoint(with: ["clear", "empty", "wipe"]) && !Editing.isAll(clip) {
                let k = try f.clips(clip), has = [("effects", k.contains { !$0.effects.isEmpty }), ("movement", k.contains { $0.props.values.contains(where: \.isAnimated) }), ("masks", k.contains { !$0.masks.isEmpty })], ways = has.compactMap { $0.1 ? Editing.only($0.0, nil, clip, f) : nil }
                throw CommandError("Nothing was deleted: “\(word)” can mean \(names(k, f.comp)) or only what was put on \(k.count == 1 ? "it" : "them").\(ways.map { " " + $0 }.joined()) To delete \(k.count == 1 ? "the clip" : "the clips"): \(Show.call(o.name, ["clip": clip])).")
            }
            if sort.isEmpty || !open && call["clip"]?.text.flatMap(f.none) != nil { return try o.run(call) }
            let named = open ? [] : try f.clips(call["clip"] ?? "?").filter { !stay.contains($0.id) }, c = f.comp, odd = named.filter { !fits($0, c) }
            if !open, odd.isEmpty { return try o.run(call) }
            if own, !odd.isEmpty, odd.count == named.count, odd.allSatisfy({ $0.kind == .video || $0.kind == .comp }),
               let d = call.handed(to: "set", without: "ripple", ["set": ["muted": true]], "\(Finder.some(odd, 4)) \(odd.count == 1 ? "is a video" : "are videos"), so set was used: “muted” takes the sound away and leaves the picture.") { throw Detour(op: lasting(word, d.op), args: d.args, note: when(call.rest, nil).names.isEmpty ? d.note : "") }
            // What it says can be what is named, too, or lie over it.
            let every = c.clips.filter { fits($0, c) && !stay.contains($0.id) }.sorted { $0.start < $1.start }, over = every.filter { k in odd.contains { k.start < $0.end && $0.start < k.end } }
            // ("text": "Hello" beside a video names the text.)
            let told = open ? nil : call.takeRest(says).lazy.compactMap { try? f.clips($0.value) }.first { !$0.isEmpty && $0.allSatisfy { fits($0, c) } }
            let good = told ?? named.filter { fits($0, c) }, right = good.isEmpty ? over.isEmpty ? every : over : good, each = Titles.each(right, c).map(\.named), none = "There are no \(main.many) \(main.one == "a video" && sort.count > 1 ? "over the main lane" : "on the timeline")."
            if open {
                if right.isEmpty {
                    if main.one == "a sound", case let k = c.clips.filter(sounds), !k.isEmpty { throw CommandError("Nothing on the timeline is only a sound. \(mute(k))") }
                    _ = call.takeRest(Stretch.isEnd)
                    return CommandResult("Nothing to delete. \(none) \(f.roster())")
                }
                if let s = when(call.rest, nil).part {
                    let (a, b) = try Editing.times(s, 0, c.duration, isOne: false, f), there = Titles.each(right.filter { $0.start < b - c.frame && $0.end > a + c.frame }, c).map(\.named)
                    throw CommandError("delete_clips needs “clip”: which one is to go. \(there.isEmpty ? "Of the \(main.many) none is in \(Show.span(a, b)): \(names(right, c))." : there.prefix(3).map { k in "To take \(names(k, c)) out of \(Show.span(a, b)): \(Editing.piece(k, a, b, ["op": "delete_clips"], call, c.frame))." }.joined(separator: " "))")
                }
                throw CommandError("delete_clips needs “clip”: which one is to go. \(each.count < 3 ? each.map { way($0, c) }.joined(separator: " ") : "There are \(each.count) \(main.many): \(names(right, c)). \(way(right, c, "all of them"))")\(loud.isEmpty ? "" : " " + mute(loud))")
            }
            let what = main.one == "something over the main lane" ? "on \(Set(odd.map(\.lane)).count == 1 ? Show.lane(odd[0].lane) : "other lanes")" : odd.count == 1 ? odd[0].article : ""
            let heard = main.one == "a sound" ? odd.filter(sounds) : []
            throw CommandError("“\(word)” is about \(main.one), and \(Finder.some(odd, 4)) \(odd.count == 1 ? "is \(what)" : what.isEmpty ? "are something else" : "are \(what)"), so nothing was deleted. \(right.isEmpty ? none : good.isEmpty && over.isEmpty && each.count > 1 ? "The \(main.many) are \(names(right, c))." : way(right, c)) \(heard.isEmpty ? way(odd, c) : mute(heard))")
        })
        out.said = word
        return out
    }

    // MARK: Names put together

    /// "create_video", "get_timeline_info", "add_audio_clip": a command by the words of its name. In each line: one of the first words, one of the second (- for none), and what else may be there.
    /// The first line that has a place for all of them counts.
    private static let lines: [(op: String, first: Set<String>, second: Set<String>, more: Set<String>)] = """
    help | help tools commands functions command | - | what can you do me list search find show get available all
    help | what | can | you i do
    list_projects | projects | - | list get show all my open recent
    export_status | status progress check wait | export render rendering job exporting | get for is done
    contact_sheet | storyboard filmstrip contactsheet | - | get show create make generate render view
    contact_sheet | timeline video | preview view see | whole
    render_frame | screenshot thumbnail snapshot | - | get take generate create make capture video
    render_frame | frame still preview poster image | preview render get show capture grab extract take save export generate create view see make | current single at time
    export_video | export encode output write save render convert finalize finish | mp4 gif mov prores video videofile file timeline project movie output encode as final render sequence composition | start to disk as the
    export_video | output encode render | - | final start video
    undo | undo revert rollback | - | last change changes action step edit
    create_project | create new make start init initialize begin setup add | project sequence composition comp timeline draft video movie film edit | new empty
    read_project | get read show list describe inspect view fetch load print current project timeline sequence | project timeline sequence composition edit layers tracks clips details state info information status structure selection selected playhead summary contents | all current clips info time position
    add_captions | transcribe transcription transcript captions caption subtitles subtitle srt vtt speech | - | generate create make auto automatic automatically add burn write get to text track file audio video from
    analyze_media | detect find get analyze analyse scene beat silence music audio | scenes scene beats beat tempo bpm silence silences shots detection music song audio video | in changes cuts
    look_at_media | get read show inspect view probe ffprobe describe understand media video image file | info information metadata details media video image probe ffprobe file | the
    look_at_media | probe ffprobe metadata mediainfo | - | get read
    list_media | get list show | media assets asset files footage sources bin videos images photos pictures songs | all imported
    list_media | list | video image photo picture music audio song | all imported
    apply_look | load import apply add use | lut cube | file color
    add_clip | import | add place insert | and to timeline clip media
    import_media | import upload load bring | media video videos audio image images photo photos clip clips asset assets file files song music footage folder | in
    import_media | add | asset assets footage | -
    add_captions | add | captions subtitles | to video
    add_clip | add insert append place put attach drop use | video videos image images photo photos picture pictures audio music song sound clip clips segment timeline sequence | to on the at file layer
    trim | trim shorten lengthen extend | video clip duration length segment | clip of start end
    trim | change adjust | duration length | video clip of start end
    trim | set change adjust update modify edit | end | clip video text title caption image music audio song sound time of the
    delete_clips | remove delete clear erase | layer element item object overlay text title shape image picture photo caption captions subtitle subtitles texts titles overlays logo watermark sticker emoji shapes images pictures photos video videos footage shot scene track lane | clip clips the from timeline video all
    delete_clips | remove delete clear erase | music song songs audio sound sounds soundtrack voiceover narration | clip clips the from timeline video all background track file
    delete_clips | remove delete clear erase empty reset wipe | all everything timeline | clip clips the from
    delete_clips | clear empty reset wipe | project | the whole
    delete_range | remove delete cut drop take | segment section part range portion piece stretch | out of the from
    split | cut razor divide slice chop blade split | video clip timeline at in half two playhead cut | the
    move | change swap sort shuffle rearrange reorder nudge slide shift set drag | order clips clip start position sequence | time of
    move | nudge rearrange swap | - | -
    duplicate | loop repeat clone copy | clip video segment audio music clips | -
    animate | set create add make insert animate value | keyframe keyframes | clip text layer property at time value position scale opacity rotation video audio volume
    animate | animate | clip text title layer image photo video property position scale opacity rotation | value over time
    animate | animation animations motion | - | set add apply change create make use clip text title caption layer image photo video to preset
    ease | ease smooth | keyframes keyframe animation | -
    add_effect | add apply put use insert | fx vfx effect effects filter filters | video image clip visual to audio
    remove_effect | remove delete clear | fx vfx filter filters effect effects | all from clip video
    describe_effect | effect filter | show describe explain inspect view | -
    describe_effect | effect filter fx | info information details settings parameters params options | get show describe list
    set_effect | modify update change set edit adjust configure tweak | effect filter fx | settings parameters params parameter value property
    list_effects | list get show find search available | effects filters fx presets | all available video clip
    add_transition | transition transitions crossfade xfade dissolve | - | add apply set change create insert put between clips two videos make
    add_title | title intro outro third card opener | - | lower add create make insert screen end opening closing
    add_text | text heading headline emoji label words | - | add create make insert overlay draw burn write clip layer put on screen
    add_shape | add draw create insert make | shape rectangle rect circle ellipse arrow line box square star triangle polygon | clip layer
    add_solid | add create make new insert | solid color background colour | layer clip
    replace_media | replace swap change | audio music footage media video image photo source song | clip file
    duck_music | duck ducking sidechain | - | audio music auto under voice
    set_lane | mute solo hide lock unmute show unlock rename | track lane layer | -
    show | select seek focus go jump | clip clips playhead cursor | to the time
    show | set move | playhead cursor | to the time
    add_markers | add set create | chapter chapters cue marker | point at
    update_project | set change update | background resolution format fps ratio project size | aspect frame rate color video canvas settings the of
    speed_ramp | ramp ramping | - | speed velocity create add apply
    reverse | reverse | video clip playback audio | -
    freeze_frame | freeze | - | add create insert make frame
    group | create make | compound group nested | clip clips comp composition sequence
    ungroup | unnest | - | clip clips sequence comp composition
    check | verify validate review lint | - | video timeline project edit the
    check | check | video timeline edit | the
    check | check find get list show | errors problems issues mistakes | for the all in video timeline project
    set | set change adjust update modify edit transform increase decrease | property properties attribute attributes element transform params clip layer | values value of
    """.split(separator: "\n").map { line in
        let p = line.split(separator: "|").map { Set($0.split(separator: " ").map(String.init).filter { $0 != "-" }) }
        return (p[0].first ?? "", p[1], p[2], p[3])
    }

    private static func built(_ word: String, _ given: inout [String: JSON]) -> (String, [String: JSON])? {
        let w = Op.words(word), all = Set(w)
        func has(_ names: String...) -> Bool { given.keys.contains { names.contains(Easing.key($0)) } }
        // "set_rotation", "adjust_brightness", "set_text_position": the rest is the property.
        let left = w.dropFirst().filter { !["clip", "video", "layer", "the"].contains($0) }, bare = left.dropLast().filter { k in !sorts.contains { $0.words.contains(k) } } + left.suffix(1)
        if w.count > 1, ["set", "change", "adjust", "update", "modify", "edit", "replace"].contains(w[0]), let name = [left, bare].map({ $0.joined(separator: "_") }).first(where: { Setter.known.contains(Easing.key($0)) || $0 == "content" }), w[0] != "replace" || name == "text" {
            return valued(name, &given)
        }
        guard !w.isEmpty, let l = lines.first(where: { l in
            // (Two different words, when both are needed.)
            all.contains { a in l.first.contains(a) && (l.second.isEmpty || all.contains { $0 != a && l.second.contains($0) }) } && all.allSatisfy { l.first.contains($0) || l.second.contains($0) || l.more.contains($0) }
        }) else { return nil }
        switch l.op {
        case "export_video": return (l.op, all.contains("gif") ? ["format": "gif"] : all.contains("prores") ? ["format": "prores"] : [:])
        case "analyze_media": return (l.op, all.contains { $0.hasPrefix("beat") || ["tempo", "bpm"].contains($0) } ? ["find": "beats"] : all.contains { $0.hasPrefix("scene") || $0 == "shots" } ? ["find": "scenes"] : all.contains { $0.hasPrefix("silence") } ? ["find": "silence"] : [:])
        case "delete_clips": return (l.op, all.isDisjoint(with: ["captions", "subtitles"]) ? [:] : ["clip": "captions"])
        case "delete_range": return (has("clip", "clips", "clipid", "id") && !has("from", "start", "starttime") ? "delete_clips" : w[0] == "cut" && !all.contains("out") && Stretch(given)?.to != nil ? "split" : l.op, [:])
        case "split": return (l.op, all.contains("playhead") ? ["at": "playhead"] : [:])
        case "animate": return (!has("property", "properties", "keyframes", "from", "to", "values") && has("animation", "motion", "preset", "style", "effect", "type", "name") ? "apply_motion" : l.op, [:])
        case "add_title":
            if all.contains("third") { return third(&given) }
            return (has("text", "content") && !has("title", "template", "design", "preset", "style") ? "add_text" : l.op, [:])
        case "add_shape": return (l.op, w.first { !["add", "draw", "create", "insert", "make", "shape", "clip", "layer"].contains($0) }.map { ["shape": .string($0 == "rect" || $0 == "box" ? "rectangle" : $0)] } ?? [:])
        case "set_lane":
            let flags: [String: (String, Bool)] = ["mute": ("muted", true), "unmute": ("muted", false), "hide": ("hidden", true), "show": ("hidden", false), "lock": ("locked", true), "unlock": ("locked", false)]
            return (l.op, all.compactMap { flags[$0] }.first.map { [$0.0: .bool($0.1)] } ?? [:])
        default: return (l.op, [:])
        }
    }

    /// Something of the library by its name: "vhs", "add_glow_effect", "crossfade_transition".
    private static func library(_ word: String, _ given: [String: JSON]) -> (String, [String: JSON])? {
        _ = CommandEngine.library
        var w = Op.words(word)
        if w.count > 1, ["add", "apply", "make", "use", "do", "put"].contains(w[0]) { w.removeFirst() }
        let kinds = ["effect": "effect", "filter": "effect", "transition": "transition", "motion": "motion", "animation": "motion", "generator": "generator", "title": "title", "look": "look", "grade": "look"]
        while w.count > 1, ["clip", "clips", "video", "layer"].contains(w[w.count - 1]) { w.removeLast() }
        var kind = w.count > 1 ? kinds[w[w.count - 1]] : nil
        if kind != nil { w.removeLast() } else if given.keys.contains(where: { ["fromclip", "toclip", "between", "side"].contains(Easing.key($0)) }) { kind = "transition" }
        let name = w.joined(separator: " "), k = Easing.key(name)
        // (A sticker to add is a picture, not the effect that makes a sticker of one. A clip that is stretched gets slower, and no transition.)
        guard k.count > 1, k != "sticker" || given.keys.contains(where: Finder.isClip), k != "stretch" || kind != nil || w.count == Op.words(word).count, k != "splitscreen" || kind != nil else { return nil }
        func want(_ s: String) -> Bool { kind == nil || kind == s }
        func same(_ id: String, _ n: String) -> Bool { Easing.key(id) == k || Easing.key(n) == k }
        // What is put on a clip, and what makes a new one.
        let onto = kind != nil || given.keys.contains { ["clip", "clips", "clipid", "clipids", "id", "target"].contains(Easing.key($0)) }, new = kind != nil || !onto
        if want("motion"), PresetRegistry.shared.motions.contains(where: { same($0.id, $0.name) }) { return ("apply_motion", ["motion": .string(name)]) }
        if want("effect"), Words.known(name, [.filter, .audio]) != nil { return ("add_effect", ["effect": .string(name)]) }
        if want("transition"), Words.known(name, [.transition]) != nil { return ("add_transition", ["transition": .string(name)]) }
        // "slide_in_left", "bounce_in"
        if want("motion"), onto, let m = MotionWords.sure(name) { return ("apply_motion", ["motion": .string(m)]) }
        if want("generator"), new, Words.known(name, [.generator]) != nil { return ("add_generator", ["generator": .string(name)]) }
        if want("title"), new, Words.allTitles.contains(where: { $0.word == k }) || PresetRegistry.shared.titles.contains(where: { same($0.id, $0.name) }) { return ("add_title", ["title": .string(name)]) }
        if want("stack"), PresetRegistry.shared.stacks.contains(where: { same($0.id, $0.name) }) { return ("apply_stack", ["stack": .string(name)]) }
        if want("look"), Words.look(name) != nil { return ("apply_look", ["look": .string(name)]) }
        return nil
    }

    /// What to say about things that work in another way here. `what` is an "effect" or a "transition" when it was looked for as one.
    static func advice(_ word: String, instead what: String? = nil) -> String? {
        let key = Easing.key(word)
        if what == "transition" { return nil }
        switch key {
        case "stabilizevideo", "stabilizeclip", "removeshake", "deshake", "fixshake": return "add_effect with “effect”: “steady” takes the shake out of a clip."
        case "3drotate", "3drotation", "rotate3d", "rotation3d", "3dtilt", "tilt3d", "3dtransform", "basic3d": return "Turning in 3D is a property of a clip: set with rotationX (forward and back) and rotationY (to the side) in degrees; animate moves them."
        case "fliphorizontal", "flipvertical", "fliph", "flipv", "hflip", "vflip", "horizontalflip", "verticalflip", "mirrorhorizontal", "mirrorvertical": return "Flipping is a property of a clip: set with “flip”: “horizontal” or “vertical”."
        case "zoom", "zoomeffect", "slowzoom", "zoomin", "zoomout": return what.map { _ in "A slow zoom is a movement: apply_motion with “motion”: “Slow Push In” or “Slow Pull Out”. Any other is animate with “property”: “scale”." }
        case "opacity", "transparency", "scale", "position", "rotation", "rotate", "resize", "volume", "blendmode": return what.map { _ in "“\(word)” is a property of a clip: set changes it, animate moves it." }
        case "solid", "solidcolor", "plaincolor", "blackscreen": return what.map { _ in "A plain color is a clip of its own: add_solid with “color”: “black”." }
        case "speed", "slowmotion", "slowmo", "fastforward", "timelapse", "timeremap", "timeremapping": return what.map { _ in "Speed is a property of a clip: set with “speed”: 0.5 for half as fast. speed_ramp changes it on the way." }
        case "stretchclip", "stretchclips", "stretchvideo", "stretchlayer", "timestretch", "ratestretch": return "A clip gets longer or shorter in time by its speed: set with “speed”: 0.5 makes it twice as long, 2 half as long."
        case "crop", "cropclip", "cropvideo": return "Cropping is a property of a clip: set with cropLeft, cropRight, cropTop and cropBottom in percent."
        case "caption", "captions", "subtitle", "subtitles", "autocaptions", "closedcaptions": return what.map { _ in "Captions are texts on a lane of their own: add_captions makes them from a list of {start, end, text} or from SRT." }
        case "play", "playvideo", "previewvideo", "watch", "watchvideo", "playback", "pause", "stop": return "A video can't be played for you: contact_sheet shows all of it at a glance, render_frame one moment, and show puts it on the screen of the person."
        case "addtrack", "createtrack", "newtrack", "addlane", "createlane", "addlayer", "createlayer", "addvideotrack": return "Lanes need not be made: give a clip “lane”: 1 (or 2, -1…) and it is there."
        case "addwatermark", "watermark", "addlogo": return "Use add_text for words or add_clip for a picture, with \"at\": 0, the “duration” of the video, \"position\": \"bottom right\", “opacity” and, for a picture, “scale”."
        case "faceblur", "blurface", "blurfaces", "hideface", "hidefaces", "anonymize": return "add_effect with “effect”: “hideFaces” finds the faces by itself and stays on them."
        case "trackcamera", "cameratracking", "cameratracker", "3dcameratracker": return "The camera itself isn't worked out, but whatever stands still in the picture can be followed: track with a “box” around it, and what is hung on that stays there."
        case "rotoscope", "rotobrush": return "add_effect with “effect”: “cutout” cuts out the main person or thing. For anything else: add_mask, and track with “effect”: \"mask\" makes it go along with what moves."
        case "addnullobject", "addnull", "nullobject", "createnull", "addcamera": return "It isn't needed: “parent” in set lets clips follow another one, and group makes one clip of several."
        case "voiceover", "texttospeech", "tts", "generatevoice", "speak", "generatemusic", "generateaudio", "generateimage", "generatevideo", "createimage": return "That can't be made here: bring it as a file with import_media or add_clip. add_generator makes backgrounds, add_text writes."
        case "swap", "swapclips": return "Two clips change places with move {\"clip\": \"c1\", \"swap\": \"c3\"}; another order is move {\"clip\": \"c3\", \"before\": \"c1\"}."
        // (As a style or an effect it is one picture in several panels.)
        case "splitscreen" where what == nil, "sidebyside" where what == nil: return "Two clips side by side: move one of them to the start of the other with “lane”: 1. Then set both with \"cropLeft\": 25 and \"cropRight\": 25, one with \"x\": \"25%\" and the other with \"x\": \"75%\"."
        case "sticker", "addsticker", "addstickers", "addgif", "addsvg": return "Stickers are pictures: add_clip with the file, \"position\": \"top right\" and “scale”. add_text writes an emoji, add_shape draws a star, heart or bubble."
        case "closeproject", "close", "publish", "upload", "download", "install": return "Everything is saved already. export_video writes the finished file."
        default: return nil
        }
    }
}
