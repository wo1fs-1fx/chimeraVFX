import VFXCore

/// Music that fits the pictures: what is worth a word after something was done to it, with the call that puts it right.
enum Tune {
    /// The call that lets it play until a moment, and fade out there. (Told to trim it, many forgot the soft end; told both, they did one of them.)
    static func fit(_ k: Clip, until end: Double, from start: Double? = nil) -> JSON {
        var o: [String: JSON] = ["duration": .number((end - (start ?? k.start)).tidy)]
        if let start { o["start"] = .number(start.tidy) }
        if k.prop("fadeOut") == Prop(.number(0)), end - (start ?? k.start) > 3 { o["fadeOut"] = 2 }
        return ["clip": .string(k.id), "set": .object(o)]
    }

    /// Music that stops in the middle of its file, with nothing after it.
    static func breaksOff(_ k: Clip, _ p: Project, _ c: Comp) -> Bool {
        guard k.kind == .audio, p.item(k.media)?.isMusic ?? false, k.enabled, !k.muted, k.duration > 3, k.prop("fadeOut") == Prop(.number(0)), k.prop("volume").keys.isEmpty, k.prop("volume").value.number > 0, k.transitionOut == nil else { return false }
        return Timeline.handles(k, in: p).after > 0.5 && !c.clips.contains { $0.id != k.id && $0.kind == .audio && $0.start < k.end + 0.3 && $0.end > k.end + 0.3 }
    }

    static func end(_ k: Clip, _ p: Project, _ c: Comp) -> String? {
        breaksOff(k, p, c) ? "\(k.label) breaks off at \(Show.time(k.end)), in the middle of its file. To let it fade out there: \(Show.call("set", ["clip": .string(k.id), "set": ["fadeOut": 2]]))." : nil
    }

    /// "volume": 0 was meant to be a fade at the end, and the song was there without being heard.
    static func unheard(_ k: Clip) -> String? {
        guard k.kind == .audio, k.prop("volume").keys.isEmpty, k.prop("volume").value.number == 0 else { return nil }
        return "\(k.id) can't be heard at “volume” 0. If it was only to fade out at its end: \(Show.call("set", ["clip": .string(k.id), "set": ["volume": 100, "fadeOut": 2]]))."
    }
}
