import EditCore
import EditEffects

/// What is in a video and what isn't, in a few lines, so that it can be held against what was asked for.
enum Contents {
    private static let most = 8

    static func lines(_ p: Project, _ c: Comp) -> String {
        let places = places(p, c), on = places[0].seen, parts = Set(Titles.all(c).joined().map(\.id))
        // (Between clips that nobody sees there is no cut, and what they fade from isn't the video.)
        var row = c
        row.clips.removeAll { places[0].unseen[$0.id] != nil }
        let ends = ends(row, main: true)
        func isPicture(_ k: Clip) -> Bool { k.kind.isVisual && ![.text, .null, .adjustment].contains(k.kind) && !Check.isHeard(k, p) }
        func picture(_ k: Clip) -> String {
            let inside = places.first { $0.group?.id == k.id }?.seen.filter(isPicture) ?? []
            return "\(k.label) \(k.lane == 0 ? Show.seconds(k.duration) : Show.span(k))\(done(k, c, (inside.isEmpty ? [] : ["with \(Finder.some(inside, 4)) in it"]) + (ends.clips[k.id] ?? [])))"
        }
        let pictures = on.filter { isPicture($0) && !parts.contains($0.id) }
        var out = ["\(Show.long(c.duration)) long, \(c.width)×\(c.height)"]
        if case let (a, b) = (c.rangeIn ?? 0, min(c.rangeOut ?? c.duration, c.duration)), c.id == p.main, b - a < c.duration - c.frame { out.append("Only \(Show.span(a, b)) of it is written to a file: that is the “range” of the project. If it was not asked for: \(Show.call("update_project", ["project": .string(p.id), "range": "all"]))") }
        for (name, list) in [("Pictures", pictures.filter { $0.lane == 0 }), ("Pictures on other lanes", pictures.filter { $0.lane != 0 })] where !list.isEmpty {
            out.append("\(name): \(some(list, picture))")
        }
        if pictures.isEmpty { out.append("Pictures: none") }
        if let s = Output.cuts(row) { out.append(String(s.hasSuffix(".") ? s.dropLast() : s[...])) }
        out += ends.video
        let all = on.filter { $0.kind == .adjustment }
        if !all.isEmpty { out.append("Over everything: \(some(all) { "\($0.label) \(Show.span($0))\(done($0, c, ends.clips[$0.id] ?? []))" })") }
        let words = places.flatMap(words), captions = places.flatMap(\.seen).filter { $0.notes == Structure.note }
        out.append("Words: \(words.isEmpty && captions.isEmpty ? "none" : (words.isEmpty ? [] : [some(words.sorted { $0.at < $1.at }, \.text)]).joined() + (captions.isEmpty ? "" : "\(words.isEmpty ? "" : ", and ")\(Read.count(captions.count, "caption"))"))")
        let heard = places.flatMap { q in q.on.filter { q.isHeard($0, p) }.map { (clip: $0, place: q) } }, sounds = heard.filter { $0.clip.kind == .audio }, own = heard.filter { $0.clip.kind == .video && !isSilent($0.clip) }
        out.append("Music and other sounds: \(sounds.isEmpty ? "none" : some(sounds) { "\($0.clip.label)\($0.place.name) \(Show.span($0.clip))\(sound($0.clip, p, $0.place.comp))" })\(own.isEmpty ? "" : "\(sounds.isEmpty ? ", only" : ", and") what \(own.count > 4 ? Read.count(own.count, "video") : Read.list(own.map(\.clip.id))) recorded")")
        // (What is there without being seen was added a second time.)
        func lost(_ q: Place, _ why: [ID: String]) -> [String] {
            let list = q.comp.clips.filter { why[$0.id] != nil }, reasons = list.compactMap { why[$0.id] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return reasons.map { w in "\(Finder.some(list.filter { why[$0.id] == w }, 5))\(q.name) (\(w))" }
        }
        for (how, list) in [("seen", places.flatMap { lost($0, $0.unseen) } + outside(places, sound: false)), ("heard", places.flatMap { lost($0, $0.unheard) } + outside(places, sound: true))] where !list.isEmpty { out.append("There, but not \(how): \(some(list) { $0 })") }
        return out.map { "- \($0)." }.joined(separator: "\n")
    }

    /// The timeline or a group, with what can be seen and heard of it, at the times of the video.
    private struct Place {
        var group: Clip?
        let comp: Comp
        /// All that isn't switched off.
        let on: [Clip]
        var isSeen = true, isHeard = true
        /// Why a clip isn't seen, and why a sound isn't heard (or a group with one in it).
        private(set) var unseen: [ID: String] = [:], unheard: [ID: String] = [:]
        var seen: [Clip] { isSeen ? on.filter { unseen[$0.id] == nil } : [] }
        var name: String { group.map { " in \($0.label)" } ?? "" }

        init(_ p: Project, _ comp: Comp, _ on: [Clip], in group: Clip? = nil, isSeen: Bool = true, isHeard: Bool = true) {
            (self.comp, self.on, self.group, self.isSeen, self.isHeard) = (comp, on, group, isSeen, isHeard)
            let solo = comp.clips.filter { $0.enabled && $0.solo }, mattes = Set(comp.clips.compactMap { $0.matte?.clip })
            func only(_ l: [Clip], _ how: String) -> String? { l.isEmpty ? nil : "only \(Read.list(l.map(\.id))) \(l.count == 1 ? "is" : "are") \(how), because of “solo”" }
            let see = only(solo.filter(\.kind.isVisual), "seen"), hear = only(solo.filter(\.kind.hasAudio), "heard")
            for k in comp.clips where k.kind != .null && !Timeline.isGap(k) && !mattes.contains(k.id) {
                let lane = comp.lane(k.lane)
                if k.kind != .audio { unseen[k.id] = !k.enabled ? "switched off" : lane.hidden ? "\(Show.lane(k.lane)) is hidden" : isClear(k) ? "at 0% opacity" : k.solo ? nil : see }
                if k.kind == .audio || k.kind == .comp && k.enabled && p.comp(k.comp)?.clips.contains(where: { $0.kind == .audio }) ?? false { unheard[k.id] = !k.enabled ? "switched off" : k.muted ? "muted" : lane.muted ? "\(Show.lane(k.lane)) is muted" : k.solo ? nil : hear }
            }
        }

        func isHeard(_ k: Clip, _ p: Project) -> Bool { isHeard && p.isHeard(k, in: comp) && (k.solo || !comp.clips.contains { $0.enabled && $0.solo && $0.kind.hasAudio }) }
    }

    /// The timeline first, then every group on it and in those.
    private static func places(_ p: Project, _ c: Comp) -> [Place] {
        func on(_ c: Comp) -> [Clip] { c.clips.filter { $0.enabled && !Timeline.isGap($0) }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) } }
        var out = [Place(p, c, on(c))], i = 0
        while i < out.count, out.count < 200 {
            let at = out[i]
            for k in at.on where k.kind == .comp {
                guard let x = p.comp(k.comp), !out.contains(where: { $0.group?.id == k.id }) else { continue }
                let plain = !k.hasTimeCurve && k.speed > 0
                out.append(Place(p, x, on(x).compactMap { y in
                    let a = !plain ? k.start : k.reversed ? k.end - (y.end - k.sourceIn) / k.speed : k.start + (y.start - k.sourceIn) / k.speed, b = plain ? a + y.duration / k.speed : k.end, from = max(a, k.start), to = min(b, k.end)
                    guard to > from + 1e-6 else { return nil }
                    var y = y
                    y.speed *= k.speed; y.reversed = y.reversed != k.reversed; y.sourceIn += (y.reversed ? b - to : from - a) * y.speed
                    (y.start, y.duration) = (from, to - from)
                    return y
                }, in: k, isSeen: at.isSeen && at.unseen[k.id] == nil, isHeard: at.isHeard(k, p) && !isSilent(k)))
            }
            i += 1
        }
        return out
    }

    /// What is in a group at a time that no clip plays of it.
    private static func outside(_ places: [Place], sound: Bool) -> [String] {
        var told: Set<ID> = []
        return places.count >= 200 ? [] : places.compactMap { q in
            guard let k = q.group, told.insert(q.comp.id).inserted else { return nil }
            let there = Set(places.filter { $0.comp.id == q.comp.id }.flatMap(\.on).map(\.id)), mattes = Set(q.comp.clips.compactMap { $0.matte?.clip }), off = sound ? q.unheard : q.unseen
            let list = q.comp.clips.filter { ($0.kind == .audio) == sound && $0.enabled && $0.kind != .null && !Timeline.isGap($0) && !there.contains($0.id) && !mattes.contains($0.id) && off[$0.id] == nil }.sorted { $0.start < $1.start }
            return list.isEmpty ? nil : "\(Titles.some(list, q.comp, 5).text)\(q.name) (\(k.id) plays only \(Show.span(k.sourceIn, k.sourceIn + k.sourceDuration)) of that group)"
        }
    }

    /// What is written in one of them. A title counts once, with all of its words.
    private static func words(_ q: Place) -> [(at: Double, text: String)] {
        let seen = q.seen, there = Dictionary(seen.map { ($0.id, $0) }) { a, _ in a }, titles = Titles.all(q.comp).map { $0.compactMap { there[$0.id] } }, parts = Set(titles.joined().map(\.id)), ends = ends(q.comp, main: q.group == nil).clips
        func line(_ t: [Clip], _ how: String) -> (at: Double, text: String) {
            let w = t.filter { $0.kind == .text }.map(\.says), a = t.map(\.start).min() ?? 0
            return (a, "“\(w.joined(separator: " / ").prefix(80))” (\(t.count == 1 ? t[0].id : Titles.ids(t))\(q.name)) \(Show.span(a, t.map(\.end).max() ?? 0))\(how)")
        }
        return titles.filter { $0.contains { $0.kind == .text } }.map { t in
            let how = t.flatMap { ends[$0.id] ?? [] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return line(t, how.isEmpty ? "" : " (\(how.joined(separator: ", ")))")
        } + seen.filter { $0.kind == .text && !parts.contains($0.id) && $0.notes != Structure.note }.map { line([$0], done($0, q.comp, ends[$0.id] ?? [])) }
    }

    /// How clips begin and end where nothing is beside them. The video itself fades where its main lane does, and not where only a title comes in like that.
    private static func ends(_ c: Comp, main: Bool) -> (video: [String], clips: [ID: [String]]) {
        var out: (video: [String], clips: [ID: [String]]) = ([], [:])
        for w in Timeline.transitions(c) where w.from == nil || w.to == nil {
            let starts = w.from == nil, color = Show.dip(w.transition), fades = ["crossfade", "dipToColor"].contains(w.transition.type)
            let how = !fades ? "\(starts ? "starts" : "ends") with \(EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type)" : starts ? "fades in\(color.map { " from \($0)" } ?? "")" : "fades \(color.map { "to \($0)" } ?? "out")"
            guard main, fades, c.clip(w.owner)?.lane == 0, starts ? w.start < c.frame : w.end > c.duration - c.frame else { out.clips[w.owner, default: []].append(how); continue }
            out.video.append("It \(how) in its \(starts ? "first" : "last") \(Show.seconds(w.end - w.start))")
        }
        return out
    }

    /// The first ones by name, and how many more there are.
    private static func some<T>(_ list: [T], _ say: (T) -> String) -> String { list.prefix(most).map(say).joined(separator: ", ") + (list.count > most ? " and \(list.count - most) more" : "") }

    /// What was done to a clip.
    private static func done(_ k: Clip, _ c: Comp, _ more: [String]) -> String {
        let fx = Show.worn(k)
        let moves = k.specs.filter { s in s.id != "text" && k.props[s.id].map { !$0.keys.isEmpty || $0.expression != nil } ?? false }.map(\.id)
        let design = moves.count > 1 && k.kind == .text ? TitleUse.find(k.id, in: c)?.preset.name : nil
        var list: [String] = Array(fx.prefix(4)) + (design.map { ["moves by its design “\($0)”"] } ?? (moves.isEmpty ? [] : ["\(Read.list(Array(moves.prefix(3)))) \(moves.count == 1 ? "changes" : "change")"]))
        if k.speed != 1 { list.append("\(k.speed.short)× speed") }
        if k.playsBackwards { list.append("reversed") }
        list += more
        return list.isEmpty ? "" : " (\(list.joined(separator: ", ")))"
    }

    private static func sound(_ seen: Clip, _ p: Project, _ c: Comp) -> String {
        let k = c.clip(seen.id) ?? seen, share = seen.duration / k.duration, out = k.prop("fadeOut").value.number * share
        if isSilent(k) { return " (at volume 0, so it can't be heard)" }
        // (Of one that its group cuts off the end isn't heard, and of one that it plays backwards the end comes first.)
        if seen.reversed != k.reversed || abs(share * seen.speed / k.speed - 1) > 0.01 { return "" }
        return out > 0 ? " (fading out in its last \(Show.seconds(out)))" : Tune.breaksOff(k, p, c) ? " (breaking off in the middle of its file)" : ""
    }

    private static func isSilent(_ k: Clip) -> Bool { isNothing(k, "volume") }
    private static func isClear(_ k: Clip) -> Bool { k.kind.isVisual && isNothing(k, "opacity") }
    private static func isNothing(_ k: Clip, _ id: String) -> Bool { let v = k.prop(id); return v.keys.isEmpty && v.expression == nil && v.value.number == 0 }

    /// What most videos have and this one hasn't got, with the call that would put it there. (What is in a group counts as well: its song would play twice.)
    static func lacks(_ p: Project) -> [(what: String, call: String)] {
        let played = Set(p.comps.flatMap(\.clips).compactMap(\.comp)), there = p.comps.filter { $0.id == p.main || played.contains($0.id) }.flatMap(\.clips), id = JSON.string(p.id), song = p.media.first { $0.kind == .audio }
        var out: [(what: String, call: String)] = []
        if !there.contains(where: { $0.kind == .audio }) { out.append(("music", Show.call("add_clip", ["project": id, "media": .string(song?.id ?? "<full path of the song>"), "end": "end", "fadeOut": 2]))) }
        if !there.contains(where: { $0.kind == .text }) { out.append(("words", Show.call("add_title", ["project": id, "texts": ["<your words>"], "at": 0, "duration": 3]))) }
        return out
    }
}
