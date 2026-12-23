import VFXCore
import VFXEffects

/// What is in a video and what isn't, in a few lines, so that it can be held against what was asked for.
enum Contents {
    private static let most = 8

    static func lines(_ p: Project, _ c: Comp) -> String {
        let on = c.clips.filter { $0.enabled && !c.lane($0.lane).hidden && !Timeline.isGap($0) }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        let titles = Titles.all(c), parts = Set(titles.joined().map(\.id)), captions = on.filter { $0.notes == Structure.note }, said = Set(captions.map(\.id))
        let pictures = on.filter { $0.kind.isVisual && ![.text, .null, .adjustment].contains($0.kind) && !parts.contains($0.id) }
        var out = ["\(Show.long(c.duration)) long, \(c.width)×\(c.height)"]
        for (name, list) in [("Pictures", pictures.filter { $0.lane == 0 }), ("Pictures on other lanes", pictures.filter { $0.lane != 0 })] where !list.isEmpty {
            out.append("\(name): \(some(list) { "\($0.label) \($0.lane == 0 ? Show.seconds($0.duration) : Show.span($0))\(done($0, c))" })")
        }
        if pictures.isEmpty { out.append("Pictures: none") }
        if let s = Output.cuts(c) { out.append(String(s.hasSuffix(".") ? s.dropLast() : s[...])) }
        for w in Timeline.transitions(c) where (w.from == nil || w.to == nil) && ["crossfade", "dipToColor"].contains(w.transition.type) {
            guard w.from == nil ? w.start < c.frame : w.end > c.duration - c.frame else { continue }
            let color = Show.dip(w.transition), t = Show.seconds(w.end - w.start)
            out.append(w.from == nil ? "It fades in\(color.map { " from \($0)" } ?? "") in its first \(t)" : "It fades \(color.map { "to \($0)" } ?? "out") in its last \(t)")
        }
        let all = on.filter { $0.kind == .adjustment }
        if !all.isEmpty { out.append("Over everything: \(some(all) { "\($0.label) \(Show.span($0))\(done($0, c))" })") }
        // A title counts once, with all of its words.
        let words = titles.compactMap { t -> (at: Double, text: String)? in
            let w = t.filter { $0.kind == .text && $0.enabled }.map(\.says)
            return w.isEmpty ? nil : (t[0].start, "“\(w.joined(separator: " / ").prefix(80))” (\(Titles.ids(t))) \(Show.span(t.map(\.start).min() ?? 0, t.map(\.end).max() ?? 0))")
        } + on.filter { $0.kind == .text && !parts.contains($0.id) && !said.contains($0.id) }.map { ($0.start, "“\($0.says.prefix(80))” (\($0.id)) \(Show.span($0))\(done($0, c))") }
        out.append("Words: \(words.isEmpty && captions.isEmpty ? "none" : (words.isEmpty ? [] : [some(words.sorted { $0.at < $1.at }, \.text)]).joined() + (captions.isEmpty ? "" : "\(words.isEmpty ? "" : ", and ")\(Read.count(captions.count, "caption"))"))")
        let sounds = on.filter { $0.kind == .audio && !$0.muted && !c.lane($0.lane).muted }, own = on.filter { $0.kind == .video && !$0.muted && !c.lane($0.lane).muted && p.item($0.media)?.hasAudio ?? false }
        out.append("Music and other sounds: \(sounds.isEmpty ? "none" : some(sounds) { "\($0.label) \(Show.span($0))\(sound($0, p, c))" })\(own.isEmpty ? "" : "\(sounds.isEmpty ? ", only" : ", and") what \(own.count > 4 ? Read.count(own.count, "video") : Read.list(own.map(\.id))) recorded")")
        return out.map { "- \($0)." }.joined(separator: "\n")
    }

    /// The first ones by name, and how many more there are.
    private static func some<T>(_ list: [T], _ say: (T) -> String) -> String { list.prefix(most).map(say).joined(separator: ", ") + (list.count > most ? " and \(list.count - most) more" : "") }

    /// What was done to a clip.
    private static func done(_ k: Clip, _ c: Comp) -> String {
        let fx = k.effects.filter(\.enabled).map { EffectRegistry.shared[$0.type]?.name ?? $0.type }.filter { $0 != k.name }
        let moves = k.specs.filter { s in s.id != "text" && k.props[s.id].map { !$0.keys.isEmpty || $0.expression != nil } ?? false }.map(\.id)
        let design = moves.count > 1 && k.kind == .text ? TitleUse.find(k.id, in: c)?.preset.name : nil
        let list = fx.prefix(4) + (design.map { ["moves by its design “\($0)”"] } ?? (moves.isEmpty ? [] : ["\(Read.list(Array(moves.prefix(3)))) \(moves.count == 1 ? "changes" : "change")"])) + (k.speed == 1 ? [] : ["\(k.speed.short)× speed"])
        return list.isEmpty ? "" : " (\(list.joined(separator: ", ")))"
    }

    private static func sound(_ k: Clip, _ p: Project, _ c: Comp) -> String {
        let v = k.prop("volume"), out = k.prop("fadeOut").value.number
        if v.keys.isEmpty, v.expression == nil, v.value.number == 0 { return " (at volume 0, so it can't be heard)" }
        return out > 0 ? " (fading out in its last \(Show.seconds(out)))" : Tune.breaksOff(k, p, c) ? " (breaking off in the middle of its file)" : ""
    }

    /// What most videos have and this one hasn't got, with the call that would put it there.
    static func lacks(_ p: Project) -> [(what: String, call: String)] {
        let c = p.mainComp, id = JSON.string(p.id), song = p.media.first { $0.kind == .audio }
        var out: [(what: String, call: String)] = []
        if !c.clips.contains(where: { $0.kind == .audio }) { out.append(("music", Show.call("add_clip", ["project": id, "media": .string(song?.id ?? "<full path of the song>"), "end": "end", "fadeOut": 2]))) }
        if !c.clips.contains(where: { $0.kind == .text }) { out.append(("words", Show.call("add_title", ["project": id, "texts": ["<your words>"], "at": 0, "duration": 3]))) }
        return out
    }
}
