import EditCore
import Foundation

/// What arguments and properties are called elsewhere: in other programs and their scripts, in ffmpeg, CSS and moviepy, and by models that guess.
/// Looked at after the names that belong to a command itself. All in small letters and without dashes.
enum Spoken {
    private static func sets(_ list: [String: String]) -> [String: Set<String>] { list.mapValues { Set($0.split(separator: " ").map(String.init)) } }

    /// For an argument the words that mean it in every command that has it.
    private static let arguments: [String: Set<String>] = sets([
        "media": "uri input inputs location asset assets footage resource clippath mediafiles inputfiles videofiles",
        "file": "destination dest savepath saveto saveas savelocation outfile exportto target location",
        "text": "words label body copy line lines phrase sentence heading headline",
        "at": "insertat attime insertiontime insertposition insertpoint timestamp timestamps timecode timelineposition timelinetime cuttime cutat cutpoint cutpoints splitpoint splitpoints when moment playhead seconds offset position delay",
        "start": "delay startdelay",
        "end": "stop finish endat stopat",
        "duration": "toduration maxduration maxlength targetlength newlength seconds clipduration cliplength runtime lasts hold holdtime",
        "lane": "trackindex tracknumber tracknum trackid trackname tracktype layerindex layernumber layername zindex zorder stackorder order channel",
        "settings": "config configuration controls attributes values arguments customsettings",
        "font": "fontname fontface",
        "format": "dimensions canvassize canvas framesize videosize outputsize platform",
        "size": "outputsize framesize videosize",
        "background": "bgcolor canvascolor fill",
        "notes": "description about comment comments summary",
        "clip": "source on onto to object element item layername targetclip applyto",
        "motion": "effect style movement",
        "from": "begin", "ease": "easingfunction timingfunction easetype easingtype",
    ])
    /// Words that can as well be a setting of an effect or a property of the clip.
    private static let unsure: Set<String> = ["offset", "position", "delay", "order", "to", "values", "fill", "seconds", "source", "style", "hold", "line", "lines"]

    /// The argument that a name means. `loose`: what isn't an argument can be a property or a setting there.
    static func argument(_ name: String, of op: Op, given: [String: JSON], loose: Bool) -> Arg? {
        let k = Easing.key(name)
        if loose, unsure.contains(k) { return nil }
        return op.args.first { given[$0.name] == nil && arguments[$0.name]?.contains(k) == true }
    }

    // MARK: Properties of clips

    private static let properties: [String: String] = {
        var m: [String: String] = [:]
        for (name, words) in sets([
            "speed": "speedfactor speedmultiplier speedratio playbackrate clipspeed timescale",
            "volume": "audiovolume soundvolume clipvolume volumelevel audiolevel soundlevel",
            "muted": "silent silenced noaudio nosound audiomuted muteaudio",
            "fadeIn": "audiofadein soundfadein fadeinduration fadeintime fadeinlength audiofadeinduration",
            "fadeOut": "audiofadeout soundfadeout fadeoutduration fadeouttime fadeoutlength audiofadeoutduration",
            "flipHorizontal": "flipx mirrorx hflip fliphorizontally mirrorhorizontal", "mirrored": "flipped ismirrored isflipped", "flipVertical": "flipy mirrory vflip flipvertically mirrorvertical",
            "lane": "order zindex zorder stackorder trackindex tracknumber layerindex layernumber",
            "x": "posx xpos xposition xoffset offsetx translatex", "y": "posy ypos yposition yoffset offsety translatey",
            "scale": "scalefactor zoomlevel zoomfactor", "rotation": "rotationangle rotateangle degrees",
            "font": "fontname fontface", "color": "textcolour fontcolour colour foreground foregroundcolor lettercolor", "leading": "linespacing", "tracking": "charspacing characterspacing kerning",
            "backgroundColor": "bgcolor textbackground textbackgroundcolor textbg highlightcolor", "strokeWidth": "borderwidth strokesize outlinesize strokethickness outlinethickness",
            "shadow": "shadowcolor textshadowcolor",
        ]) { for w in words { m[w] = name } }
        return m
    }()

    static func property(_ name: String) -> String { properties[Easing.key(name)] ?? name }

    /// Boxes that settings come in.
    private static let boxes: Set<String> = ["props", "properties", "style", "styles", "textstyle", "fontstyle", "css", "transform", "settings", "set", "values", "updates", "data", "changes", "attributes", "formatting", "newvalues", "options"]

    /// The settings in something that says several at once: a box of them, "stroke": "2px black", "style": "bold italic", "box": true. nil for a single one.
    static func several(_ name: String, _ v: JSON) -> [(name: String, value: JSON)]? {
        let k = Easing.key(name)
        if boxes.contains(k), let o = pairs(v)?.object { return o.map { ($0.key, $0.value) } }
        let words = v.text?.lowercased().split(whereSeparator: { " ,".contains($0) }).map(String.init) ?? []
        switch k {
        case "stroke", "outline", "border", "textstroke", "textoutline", "textborder":
            guard words.count > 1, let n = words.first(where: { Read.number(.string($0)) != nil }), let c = words.first(where: { $0 != n && $0 != "solid" && Read.color(.string($0)) != nil }) else { return nil }
            return [("strokeWidth", .string(n)), ("strokeColor", .string(c))]
        case "shadow", "textshadow":
            guard words.count > 1, let c = words.last(where: { Read.color(.string($0)) != nil && Read.number(.string($0)) == nil }) else { return nil }
            return [("shadow", .string(c))]
        case "box", "textbox", "background", "bg", "textbackground":
            guard v == .bool(true) || v == .bool(false) || ["true", "false", "yes", "no"].contains(words.first ?? "") else { return nil }
            return [("backgroundColor", v.bool == true ? "#000000A6" : "#00000000")]
        case "corner", "placement", "screenposition":
            return v.text.flatMap(ParamSpec.namedSpot) == nil ? nil : [("position", v)]
        case "style", "fontstyle", "textstyle":
            let all: [String: (String, JSON)] = ["bold": ("bold", true), "italic": ("italic", true), "oblique": ("italic", true), "normal": ("italic", false), "regular": ("bold", false), "uppercase": ("uppercase", true), "caps": ("uppercase", true)]
            let hits = words.compactMap { all[$0] }
            return hits.isEmpty || hits.count < words.count ? nil : hits
        default: return nil
        }
    }

    /// [{"property": "scale", "value": 120}, …] or [{"scale": 120}, …] as one {"scale": 120, …}.
    static func pairs(_ j: JSON) -> JSON? {
        let u = Call.unpacked(j)
        // (Not “? nil : u”: that nil would be a JSON null.)
        if u.object != nil { return u }
        guard let list = u.array else { return nil }
        var out: [String: JSON] = [:]
        for x in list {
            guard let o = x.object else { return nil }
            if let n = x.field("property", "name", "key", "attribute", "prop", "param")?.text, let v = x.field("value", "newvalue", "to", "new_value") { out[n] = v } else { out.merge(o) { _, b in b } }
        }
        if out.isEmpty { return nil }
        return .object(out)
    }
}
