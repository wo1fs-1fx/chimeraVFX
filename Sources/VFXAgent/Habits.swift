import Foundation
import VFXCore
import VFXRender

/// Commands of other programs ("mute", "zoom_in", "concat"), and effects and movements sent as if they were commands ("vhs", "add_glow", "fade_in").
/// Each stands for a command here. What was understood is told, so the right name can be used the next time.
enum Habits {
    /// The command a word stands for; what goes with it is added to the arguments, unless something else was said.
    static func command(_ word: String, _ given: inout [String: JSON]) -> (op: Op, note: String)? {
        guard let (name, more) = known(Easing.key(word), &given) ?? library(word, given), let op = Op.find(name) else { return nil }
        for (k, v) in more where !given.contains(where: { op.arg(k)?.answers(to: Easing.key($0.key)) ?? (Easing.key($0.key) == Easing.key(k)) }) { given[k] = v }
        let with = more.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \($0.value.string())" }.joined(separator: ", ")
        return (op, "“\(word)” is called \(name) here\(with.isEmpty ? "" : ", with \(with)").")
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
        case "flip", "flipclip", "mirror", "mirrorclip", "fliphorizontal": return ("set", ["flip": "horizontal"])
        case "flipvertical": return ("set", ["flip": "vertical"])
        case "slowmotion", "slowmo", "slowdown": return ("set", ["speed": 0.5])
        case "speedup", "fastforward": return ("set", ["speed": 2])
        case "speed", "changespeed", "setplaybackspeed", "rotate", "rotateclip", "scale", "scaleclip", "resize", "resizeimage", "position", "reposition", "rename", "renameclip", "opacity", "volume",
             "adjustvolume", "changevolume", "changeopacity", "changetext", "edittext", "styletext", "settextstyle": return ("set", [:])
        case "crop", "cropclip", "cropvideo":
            // {"left": 10, "right": 10}: how much goes at each side.
            let sides = given.filter { ["left", "right", "top", "bottom"].contains(Easing.key($0.key)) }
            guard !sides.isEmpty else { return nil }
            for k in sides.keys { given[k] = nil }
            return ("set", ["crop": .object(Dictionary(sides.map { (Easing.key($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }))])
        case "zoom", "zoomin", "slowzoom", "addzoom", "zoomeffect", "addzoomeffect", "pushin", "zoomout", "pullout":
            if has("from", "to", "keyframes", "start_scale", "end_scale", "startscale", "endscale") { return ("animate", ["property": "scale"]) }
            return ("apply_motion", ["motion": key == "zoomout" || key == "pullout" ? "Slow Pull Out" : "Slow Push In"])
        case "order", "orderclip", "arrange", "zindex", "setzindex", "zorder", "setlayer", "changelayer", "layerorder", "setlayerorder", "reorderlayers", "changelane": return ("move", [:])
        case "bringtofront", "bringforward", "movetofront", "raise", "moveup": return ("move", ["lane": "front"])
        case "sendtoback", "sendbackward", "sendbackwards", "movetoback", "movedown": return ("move", ["lane": "back"])
        case "merge", "mergeclips", "join", "joinclips", "combine", "combineclips", "compoundclip", "nestclips": return has("files", "media", "paths", "videos") ? ("add_clip", [:]) : ("group", [:])
        case "concat", "concatenate", "concatclips", "concatvideos", "concatenateclips", "concatenatevideos", "mergevideos", "joinvideos", "stitch", "addclips", "addvideos", "addimages", "addphotos",
             "addbackgroundmusic", "addmusictrack", "addaudiotrack", "addvoiceover", "addsoundeffect": return ("add_clip", [:])
        case "overlay", "addoverlay", "overlayvideo", "overlayimage", "addvideooverlay", "addimageoverlay": return ("add_clip", ["how": "connect"])
        case "pictureinpicture", "addpictureinpicture", "pip", "addpip": return ("add_clip", ["how": "connect", "scale": 32, "position": "bottom right"])
        case "overlaytext", "textoverlay", "addtextoverlay", "inserttextoverlay", "inserttext", "createtext", "drawtext", "burntext", "addtextclip", "addtextlayer": return ("add_text", [:])
        case "setbackground", "setbackgroundcolor", "setresolution", "setformat", "setaspectratio", "changeaspectratio", "setfps", "setframerate", "resizeproject": return ("update_project", [:])
        case "removebackground", "removebg", "backgroundremoval": return ("add_effect", ["effect": "cutout"])
        case "listclips", "getclips", "getprojectinfo", "projectinfo", "getprojectstate", "getstate", "describeproject", "inspectproject", "viewtimeline", "inspecttimeline", "showtimeline": return ("read_project", [:])
        default: return nil
        }
    }

    /// Something of the library by its name: "vhs", "add_glow_effect", "crossfade_transition".
    private static func library(_ word: String, _ given: [String: JSON]) -> (String, [String: JSON])? {
        _ = CommandEngine.library
        var w = Op.words(word)
        if w.count > 1, ["add", "apply", "make", "use", "do", "put"].contains(w[0]) { w.removeFirst() }
        let kinds = ["effect": "effect", "filter": "effect", "transition": "transition", "motion": "motion", "animation": "motion", "generator": "generator", "title": "title", "look": "look", "grade": "look"]
        var kind = w.count > 1 ? kinds[w[w.count - 1]] : nil
        if kind != nil { w.removeLast() } else if given.keys.contains(where: { ["fromclip", "toclip", "between", "side"].contains(Easing.key($0)) }) { kind = "transition" }
        let name = w.joined(separator: " "), k = Easing.key(name)
        guard k.count > 1 else { return nil }
        func want(_ s: String) -> Bool { kind == nil || kind == s }
        func same(_ id: String, _ n: String) -> Bool { Easing.key(id) == k || Easing.key(n) == k }
        // What is put on a clip, and what makes a new one.
        let onto = kind != nil || given.keys.contains { ["clip", "clips", "clipid", "clipids", "id", "target"].contains(Easing.key($0)) }, new = kind != nil || !onto
        if want("motion"), PresetRegistry.shared.motions.contains(where: { same($0.id, $0.name) }) { return ("apply_motion", ["motion": .string(name)]) }
        if want("effect"), Words.known(name, [.filter, .audio]) != nil { return ("add_effect", ["effect": .string(name)]) }
        if want("transition"), Words.known(name, [.transition]) != nil { return ("add_transition", ["transition": .string(name)]) }
        if want("generator"), new, Words.known(name, [.generator]) != nil { return ("add_generator", ["generator": .string(name)]) }
        if want("title"), new, Words.allTitles.contains(where: { $0.word == k }) || PresetRegistry.shared.titles.contains(where: { same($0.id, $0.name) }) { return ("add_title", ["title": .string(name)]) }
        if want("stack"), PresetRegistry.shared.stacks.contains(where: { same($0.id, $0.name) }) { return ("apply_stack", ["stack": .string(name)]) }
        if want("look"), Words.look(name) != nil { return ("apply_look", ["look": .string(name)]) }
        return nil
    }

    /// What to say about things that work in another way here.
    static func advice(_ word: String) -> String? {
        switch Easing.key(word) {
        case "crop", "cropclip", "cropvideo": return "Cropping is a property of a clip: set with cropLeft, cropRight, cropTop and cropBottom in percent."
        case "play", "playvideo", "previewvideo", "watch", "playback": return "A video can't be played for you: contact_sheet shows all of it at a glance, render_frame one moment, and show puts it on the screen of the person."
        case "addtrack", "createtrack", "newtrack", "addlane", "createlane", "addlayer", "createlayer", "addvideotrack": return "Lanes need not be made: give a clip “lane”: 1 (or 2, -1…) and it is there."
        case "addwatermark", "watermark", "addlogo": return "Use add_text for words or add_clip for a picture, with \"position\": \"bottom right\", “opacity” and, for a picture, “scale”."
        default: return nil
        }
    }
}
