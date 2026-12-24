import EditCore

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

    /// What is set on a video that is muted isn't heard. After detach_audio its sound is a clip of its own.
    static func aside(_ ids: [ID], _ set: [(name: String, value: JSON)], _ p: Project, _ c: Comp) -> String? {
        let own = ["volume", "pan", "fadein", "fadeout", "muted", "mute"], list = set.filter { own.contains(Easing.key($0.name)) }, isMute = list.contains { ["muted", "mute"].contains(Easing.key($0.name)) }
        let clips = list.isEmpty ? [] : ids.compactMap(c.clip).filter { $0.kind == .video || $0.kind == .comp }
        func sounds(_ k: Clip) -> [Clip] { c.clips.filter { $0.kind == .audio && $0.link != nil && $0.link == k.link && !ids.contains($0.id) && p.isHeard($0, in: c) } }
        let away = clips.filter { $0.muted && !sounds($0).isEmpty }, twice = clips.filter { isMute && !$0.muted && !sounds($0).isEmpty }
        if !away.isEmpty {
            let more = away.flatMap(sounds)
            return "\(Finder.some(away)) \(away.count == 1 ? "is muted, and its sound is" : "are muted, and their sounds are") \(Finder.some(more)). To set that: \(Show.call("set", ["clip": .string(more.map(\.id).joined(separator: ", ")), "set": .object(Dictionary(list.map { ($0.name, $0.value) }) { a, _ in a })]))."
        }
        if let k = twice.first { return "\(Finder.some(sounds(k))) is the sound of \(k.id), too, so it is heard twice now. To hear it once: \(Show.call("set", ["clip": .string(k.id), "set": ["muted": true]]))." }
        guard !isMute, !clips.isEmpty, clips.count == ids.count, clips.allSatisfy(\.muted), !clips.contains(where: { k in c.clips.contains { $0.kind == .audio && $0.link != nil && $0.link == k.link } }) else { return nil }
        return "\(Finder.some(clips)) \(clips.count == 1 ? "is" : "are") muted, so nothing of that is heard. To switch the sound on: \(Show.call("set", ["clip": .string(ids.joined(separator: ", ")), "set": ["muted": false]]))."
    }
}
