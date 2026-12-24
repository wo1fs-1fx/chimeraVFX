import EditCore
import EditEffects
import EditRender
import Foundation

extension Clip {
    /// c3 “beach.mov”. A text goes by what it says: in a video with many of them all are called “Caption”.
    var label: String {
        let n = kind == .text && !says.isEmpty ? says : name
        return n.isEmpty ? "\(id) (\(what))" : "\(id) “\(n.count > 32 ? String(n.prefix(30)) + "…" : n)”"
    }

    /// What it is, in a word: a clip of one color that shows a generator is that generator.
    var what: String { kind == .solid && effects.contains { $0.enabled && EffectRegistry.shared[$0.type]?.kind == .generator } ? "generator" : kind.rawValue }

    /// "a video", "an image": for sentences like "c3 is an image clip".
    var article: String { ("aeiou".contains(what.prefix(1)) ? "an " : "a ") + what }

    /// The words of a text, at its start, on one line.
    var says: String {
        guard let p = props["text"] else { return "" }
        return (p.keys.first?.v ?? p.value).text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " / ")
    }
}

extension MediaItem {
    /// (A file that is only looked at has no id.)
    var label: String { id.isEmpty ? "“\(name)”" : "\(id) “\(name)”" }
}

/// How things are written in answers: short, and in words people and small models read easily.
enum Show {
    /// The same as the beginning of a sentence. An id stays as it is: there is no “C6”.
    static func big(_ s: String) -> String { s.range(of: #"^[a-z]\d+\b"#, options: .regularExpression) == nil ? s.prefix(1).uppercased() + s.dropFirst() : s }

    /// Ids that follow each other as "c8–c31", the way a clip argument takes them, too.
    static func ids(_ list: [ID]) -> String {
        var runs: [(from: Int, to: Int)] = []
        let n = list.compactMap { Int($0.dropFirst()) }.sorted(), a = list.first?.prefix(1) ?? ""
        guard n.count == list.count else { return Read.list(list) }
        for i in n { if let l = runs.last, i == l.to + 1 { runs[runs.count - 1].to = i } else { runs.append((i, i)) } }
        return Read.list(runs.flatMap { $0.to > $0.from + 1 ? ["\(a)\($0.from)–\(a)\($0.to)"] : ($0.from...$0.to).map { "\(a)\($0)" } }, "and")
    }

    /// Effects that were put on clips, for the next call: "e3, e4", or with more than one clip "e3, e4 on c1; e5, e6 on c2".
    static func made(_ fx: [(clip: ID, ids: [ID])]) -> String {
        fx.count == 1 ? fx[0].ids.joined(separator: ", ") : fx.prefix(12).map { "\($0.ids.joined(separator: ", ")) on \($0.clip)" }.joined(separator: "; ") + (fx.count > 12 ? "…" : "")
    }

    /// An effect in a list: "e5 Glow", "e7 Glow 2", and "e8 “Bounce” (Controls)" for one with a name of its own.
    static func effect(_ e: Effect, _ k: Clip) -> String { let n = names(e, k); return n.kind.map { "\(e.id) “\(n.name)” (\($0))" } ?? "\(e.id) \(n.name)" }
    /// And in a sentence: "Glow (e5)", "“Bounce” (e8, Controls)".
    static func named(_ e: Effect, _ k: Clip) -> String { let n = names(e, k); return n.kind.map { "“\(n.name)” (\(e.id), \($0))" } ?? "\(n.name) (\(e.id))" }
    /// What it is called on this clip, and what it is, when that doesn't say so.
    private static func names(_ e: Effect, _ k: Clip) -> (name: String, kind: String?) {
        let own = k.called(e), plain = EffectRegistry.shared[e.type]?.name ?? e.type
        guard own == plain || own.hasPrefix(plain + " ") && Int(own.dropFirst(plain.count + 1)) != nil else { return (own, plain) }
        return look(e).map { ($0, plain) } ?? (own, nil)
    }

    /// The name of a look. As effects they are all called “ChimeraFX Look”.
    static func look(_ e: Effect) -> String? { e.type == ChimeraFX.effect ? e.params["look"].flatMap { look($0.value.text) } : nil }
    private static func look(_ t: String) -> String? { t.isEmpty ? nil : (try? JSON.parse(t))?["name"]?.text ?? LookStore.shared.find(t)?.name }

    /// The effects that are on in a clip, by the names people know: "VHS Tape", "the look “Hard Shadow”". One that the clip is called after goes without saying.
    static func worn(_ k: Clip) -> [String] {
        k.effects.filter(\.enabled).compactMap { e in
            let look = look(e), n = look ?? EffectRegistry.shared[e.type]?.name ?? e.type
            return n == k.name ? nil : look == nil ? n : "the look “\(n)”"
        }
    }

    /// Names are quoted in answers, and strangers' files have some that are as long as a book: of those the beginning has to do.
    static func brief(_ s: String) -> String {
        guard s.utf8.count > 5000 else { return s }
        var out = "", rest = s[...]
        while let a = rest.firstIndex(of: "“") {
            let b = rest[a...].firstIndex(of: "”") ?? rest.endIndex
            out += rest[..<a]
            out += rest.utf8.distance(from: a, to: b) > 4000 ? rest[a...].prefix(200) + "…" : rest[a..<b]
            rest = rest[b...]
        }
        return out + rest
    }

    /// An error in words. The system's own ones say it well too, but only when they are asked for their description.
    static func error(_ e: Error) -> String {
        if e is DecodingError { return ReadingNotes.explain(e) }
        guard e is CocoaError || e is POSIXError || type(of: e) is NSError.Type else { return "\(e)" }
        let n = e as NSError
        return ([n.localizedDescription, n.localizedRecoverySuggestion ?? ""]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Times are plain seconds, as in the arguments of all commands. (Small models take the length of “1–4 s” right. That of “0:01.00–0:04.00” was 2 for them,
    /// or 4, and they sent the wrong one.)
    static func time(_ t: Double) -> String { seconds(t) }
    /// How long something is.
    static func long(_ d: Double) -> String { seconds(d) }
    static func span(_ a: Double, _ b: Double) -> String { "\(TimeText.number(a))–\(seconds(b))" }
    static func span(_ c: Clip) -> String { span(c.start, c.end) }
    /// Where in a clip something happens, in the words people have for it: "in its last 0.5 s".
    static func part(_ a: Double, _ b: Double, of long: Double) -> String? {
        let first = a < 0.02, last = abs(b - long) < 0.02
        return first && last ? "over its whole length" : first && b < long ? "in its first \(seconds(b - a))" : last ? "in its last \(seconds(b - a))" : nil
    }
    static func seconds(_ d: Double) -> String { TimeText.plain(d) }

    /// The color a dip goes to, in words. nil for others.
    static func dip(_ t: Transition) -> String? {
        guard t.type == "dipToColor" else { return nil }
        let c = t.params["color"]?.value.color ?? RGBA(0, 0, 0, 1)
        return c == RGBA(0, 0, 0, 1) ? "black" : c == RGBA(1, 1, 1, 1) ? "white" : c.hex
    }

    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Read.count(Int(s / 60), "minute")) ago"
        case ..<86400: return "\(Read.count(Int(s / 3600), "hour")) ago"
        case ..<(86400 * 14): return "\(Read.count(Int(s / 86400), "day")) ago"
        default: return "on " + ISO.string(d).prefix(10)
        }
    }

    static func size(_ bytes: Int) -> String {
        let b = Double(bytes)
        return b >= 1e9 ? String(format: "%.1f GB", b / 1e9) : (b >= 1e6 ? String(format: "%.1f MB", b / 1e6) : "\(max(1, Int(b / 1000))) kB")
    }

    /// A command to copy: trim {"clip": "c2", "duration": 3}. It works as a line, too. The arguments stand in the order they have in the command.
    static func call(_ op: String, _ args: JSON) -> String {
        let list = (args["project"].map { [("project", $0)] } ?? []) + (Op.find(op)?.pairs(args) ?? [])
        return "\(op) {\(list.filter { $0.1 != .null }.map { "\"\($0.0)\": \(spaced($0.1))" }.joined(separator: ", "))}"
    }

    /// How to go on while nothing is on the timeline: calls that only have to be filled in.
    /// - Parameter idle: also when some files of the project aren't on it.
    static func next(_ p: Project, idle: Bool = false) -> String? {
        let id = JSON.string(p.id), seen = p.media.filter { $0.kind != .audio }
        guard p.mainComp.clips.isEmpty else {
            let used = Set(p.comps.flatMap(\.clips).compactMap(\.media)), rest = p.media.filter { !used.contains($0.id) }
            guard idle, !rest.isEmpty else { return nil }
            return "Not on the timeline yet: \(rest.prefix(8).map(\.label).joined(separator: ", "))\(rest.count > 8 ? " and \(rest.count - 8) more" : ""). Next: \(call("add_clip", ["project": id, "media": .string(list(rest))]))."
        }
        if seen.isEmpty {
            // In plain words: small models copy the path of an example instead of the one they were given, and take a list of calls for a plan of
            // what is still to come, the project included.
            return "Put something on its timeline now: the files you were given, with add_clip. If there are none, add_generator makes a background (gradient, starfield, synthHorizon, neonTunnel…). add_title is for words."
        }
        let sounds = p.media.filter { $0.kind == .audio }, song = sounds.first
        var montage: [String: JSON] = ["project": id]
        if let s = song { montage["music"] = .string(s.id) }
        // (Two offers side by side are both taken up, and everything is there twice. So it says that it is one or the other.)
        let one = seen.count == 1
        // (Ten of ten that were asked for "four shots of three seconds" put the files on in full, because nothing said how long that gets.)
        let films = seen.contains { $0.kind == .video }, long = seen.reduce(0) { $0 + ($1.kind == .image || $1.duration <= 0 ? 5 : $1.duration) }
        return "Next: \(call("add_clip", ["project": id, "media": .string(list(seen) + (song.map { ", \($0.id)" } ?? ""))])) puts \(one ? "it" : "them") on the timeline\(one ? "" : films ? ", one after the other, each as long as its file: \(Show.seconds(long)) together" : ", one after the other")\(song.map { sounds.count > 1 ? ", with \($0.label) under \(one ? "it" : "them")" : ", with the song under \(one ? "it" : "them")" } ?? "").\(sounds.count > 1 ? " Not in it: \(Read.list(sounds.dropFirst().prefix(4).map(\.label) + (sounds.count > 5 ? ["\(sounds.count - 5) more"] : [])))." : "")\(one || !films ? "" : " For only some seconds of each add “duration” to it.")\(seen.count > 1 || song != nil ? " Or instead of that \(call("cut_to_beat", .object(montage))) makes a whole montage\(song == nil ? "" : " with cuts on the beat")." : "")"
    }

    /// The ids for a call, of many as "m1–m14".
    private static func list(_ m: [MediaItem]) -> String { m.count > 12 ? ids(m.map(\.id)).replacingOccurrences(of: " and ", with: ", ") : m.map(\.id).joined(separator: ", ") }

    /// JSON with the spaces people put in.
    static func spaced(_ j: JSON) -> String {
        switch j {
        case .object(let o): return "{\(o.filter { $0.value != .null }.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \(spaced($0.value))" }.joined(separator: ", "))}"
        case .array(let a): return "[\(a.map(spaced).joined(separator: ", "))]"
        default: return j.string()
        }
    }

    static func lane(_ i: Int) -> String { i == 0 ? "the main lane" : "lane \(i)" }

    static func frame(_ c: Comp) -> String { "\(c.width)×\(c.height), \(c.rate.name) fps" }

    /// A value in words. A look says its name: written out it would be a page of JSON.
    static func value(_ v: Value, _ s: ParamSpec) -> String {
        guard s.kind == .look else { return s.describe(v) }
        let t = v.text
        if t.isEmpty { return "none" }
        return "“\(look(t) ?? "a grade")”"
    }

    /// An animated or fixed property: "100%", "0% → 100% in its first 0.5 s (2 keyframes)".
    static func prop(_ p: Prop, _ s: ParamSpec, full: Bool = false, of k: Clip? = nil) -> String {
        var t = value(p.value, s)
        if s.kind == .text, t.count > 80, !full { t = String(t.prefix(78)) + "…" }
        if let a = p.keys.first, let b = p.keys.last {
            if full { t = p.keys.map { k in "\(s.describe(k.v)) at \(time(k.t))\(ease(k).map { " (\($0))" } ?? "")" }.joined(separator: ", ") } else {
                t = p.keys.count == 1 ? "\(s.describe(a.v)) (1 keyframe)" : k.flatMap { part(a.t, b.t, of: $0.duration) }.map { "\(s.describe(a.v)) → \(s.describe(b.v)) \($0) (\(p.keys.count) keyframes)" } ?? "\(s.describe(a.v)) → \(s.describe(b.v)) (\(p.keys.count) keyframes, \(span(a.t, b.t)) of the clip)"
            }
        }
        if let e = p.expression { t += " expression: \(full || e.count < 60 ? e : String(e.prefix(58)) + "…")" }
        return t
    }

    /// How a keyframe leaves for the next one.
    static func ease(_ k: Keyframe) -> String? {
        if let c = k.curve { return c }
        if k.isEasyEase { return "easyEase" }
        switch k.out {
        case .hold: return "hold"
        case .auto: return "smooth"
        case .bezier: return "eased"
        case .linear: return k.into == .linear ? nil : "eased in"
        }
    }

    /// Everything that makes a clip special, for the outline: "[effects: VHS Tape] {opacity 50%, position animated}".
    static func extras(_ c: Clip, _ comp: Comp, full: Bool = false) -> String {
        var out: [String] = [], flags: [String] = []
        let fx = c.effects.map { e -> String in
            let d = EffectRegistry.shared[e.type], n = "\(effect(e, c))\(e.enabled ? "" : " (off)")"
            guard full, let d, !e.params.isEmpty else { return n }
            return n + ": " + e.params.sorted { $0.key < $1.key }.compactMap { k, p in d.param(k).map { s in "\(k) \(prop(p, s, of: c))" } }.joined(separator: ", ")
        }
        if !fx.isEmpty { out.append("[effects: \(fx.joined(separator: full ? "; " : ", "))]") }
        if !c.masks.isEmpty { out.append("[masks: \(c.masks.map { "\($0.id) \($0.shape.rawValue)" }.joined(separator: ", "))]") }
        // What a title does on its own can be a lot.
        var moving = c.specs.filter { !full && c.props[$0.id].map { $0.expression == nil && !$0.keys.isEmpty } ?? false }.map { "\($0.id) animated" }
        if moving.count > 3 { moving = c.kind == .text ? (TitleUse.find(c.id, in: comp)?.preset.name).map { ["moves by its design “\($0)”"] } ?? moving : moving }
        if moving.count > 3 { moving = moving.prefix(2) + ["\(moving.count - 2) more animated"] }
        for s in c.specs where s.id != "text" && s.id != "path" {
            guard let p = c.props[s.id] else { continue }
            if full { flags.append("\(s.id) \(prop(p, s, of: c))") } else if p.expression != nil { flags.append("\(s.id) by expression") } else if !p.keys.isEmpty { continue } else if ["opacity", "scale", "position", "volume", "rotation"].contains(s.id) || c.kind == .audio && ["fadeIn", "fadeOut"].contains(s.id) && p.value.number > 0 { flags.append("\(s.id) \(s.describe(p.value))") }
        }
        flags += moving
        if c.speed != 1 { flags.append("speed \(c.speed.short)×") }
        if c.reversed { flags.append("reversed") }
        if c.slowMotion != .repeatFrames { flags.append("slowMotion \(c.slowMotion.rawValue)") }
        if c.blend != .normal { flags.append("blend \(c.blend.rawValue)") }
        if c.fit != .fit, c.kind == .video || c.kind == .image { flags.append("fit \(c.fit.rawValue)") }
        if let p = c.parent { flags.append("follows \(p)") }
        if let m = c.matte { flags.append("shows \(m.inverted ? "outside" : "inside") \(m.clip)") }
        if c.motionBlur { flags.append("motion blur") }
        if c.muted, c.kind.hasAudio { flags.append("muted") }
        if !c.enabled { flags.append("switched off") }
        if c.solo { flags.append("solo") }
        if c.locked { flags.append("locked") }
        if !flags.isEmpty { out.append("{\(flags.joined(separator: ", "))}") }
        if let n = c.notes, !n.isEmpty { out.append("notes: \(n.prefix(full ? 300 : 60))") }
        return out.joined(separator: " ")
    }

    /// One line for a clip: "c3 video “beach.mov” 0:02.00–0:05.50 [effects: …] {…}".
    static func line(_ c: Clip, _ comp: Comp, full: Bool = false) -> String {
        var s = "\(c.id) \(c.what)"
        if c.kind == .text { s += " “\(c.props["text"] == nil ? "Title" : c.says.prefix(full ? 300 : 60))”" } else if !c.name.isEmpty { s += " “\(c.name)”" }
        s += " \(span(c))"
        // (A ramp has its own way through the file.)
        if c.kind.hasSourceTime, full || c.sourceIn > 0.005, !c.hasTimeCurve { s += " (from \(time(c.sourceIn)) of \(c.media == nil ? "what is in it" : "its file"))" }
        if let m = c.media, full { s += " media \(m)" }
        if let k = c.comp { s += " plays \(k)" }
        let x = extras(c, comp, full: full)
        return x.isEmpty ? s : s + " " + x
    }
}

/// A project as text that a small model can keep in its head.
struct Summary {
    var full = false
    /// Only what is on the timeline between these times.
    var from: Double?
    var to: Double?
    /// Clips listed for each lane before the rest is only counted.
    var limit = 60

    func text(_ p: Project, comp only: ID? = nil, files: Bool = true) -> String {
        var out: [String] = []
        let c = p.comp(only) ?? p.mainComp
        out.append("\(p.name) (project \(p.id)): \(Show.frame(c)), \(Show.long(c.duration)) long, \(Read.count(c.clips.count, "clip"))\(p.comps.count > 1 ? ", \(p.comps.count) compositions" : "")")
        if let n = p.notes, !n.isEmpty { out.append("notes: \(n.prefix(full ? 2000 : 200))") }
        let users = Dictionary(grouping: p.comps.flatMap(\.clips).filter { $0.comp != nil }) { $0.comp ?? "" }
        if c.id == p.main, only == nil { out += body(c) } else { out += [title(c, users[c.id])] + body(c) }
        // (The times are those of the video. What a group plays has its own.)
        let all = Summary(full: full, limit: limit)
        if only == nil { for x in p.comps where x.id != p.main { out.append(title(x, users[x.id])); out += all.body(x) } }
        if files, !p.media.isEmpty { out.append("media:"); out += media(p) }
        return out.joined(separator: "\n")
    }

    private func title(_ c: Comp, _ users: [Clip]?) -> String {
        "composition \(c.id) “\(c.name)” (\(Show.frame(c)), \(Show.time(c.duration))\(users.map { ", played by \($0.map(\.id).joined(separator: ", "))" } ?? "")):"
    }

    private func body(_ c: Comp) -> [String] {
        var out: [String] = []
        if c.clips.isEmpty { out.append("  empty timeline") }
        let windows = Timeline.transitions(c)
        // A title is one line, on the lowest of its lanes.
        var titles: [ID: [Clip]] = [:], parts: Set<ID> = []
        if !full { for t in Titles.all(c) { titles[t[0].id] = t; parts.formUnion(t.dropFirst().map(\.id)) } }
        func end(_ k: Clip) -> Double { titles[k.id]?.map(\.end).max() ?? k.end }
        for l in c.clips.isEmpty ? [] : Timeline.lanes(c) {
            let all = Timeline.lane(l, of: c).filter { !parts.contains($0.id) }, list = all.filter { (end($0) > from ?? -1) && ($0.start < to ?? .infinity) }
            let s = c.lane(l)
            let marks = [s.name.map { "“\($0)”" }, s.hidden ? "hidden" : nil, s.muted ? "muted" : nil, s.locked ? "locked" : nil].compactMap { $0 }.joined(separator: ", ")
            if all.isEmpty, marks.isEmpty || Timeline.lane(l, of: c).isEmpty { continue }
            out.append("  \(l == 0 ? "main lane" : "lane \(l)")\(marks.isEmpty ? "" : " (\(marks))"):\(list.count < all.count ? " (\(list.count) of \(all.count) clips)" : "")")
            var last = l == 0 ? from ?? 0 : nil
            for k in list.prefix(limit) {
                if let t = last, k.start > t + c.frame * 0.6 { out.append("    gap \(Show.span(t, k.start))") }
                if l == 0 { last = max(last ?? 0, k.end) }
                if let t = titles[k.id] { out.append("    " + Titles.line(t)); continue }
                var s = "    " + Show.line(k, c, full: full)
                for w in windows where w.owner == k.id {
                    let n = EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type
                    // A dissolve or a dip where nothing follows is a fade.
                    if w.from == nil || w.to == nil, ["crossfade", "dipToColor"].contains(w.transition.type) {
                        let color = Show.dip(w.transition)
                        s += w.from == nil ? " <fades in\(color.map { " from \($0)" } ?? "") in its first \(Show.seconds(w.end - w.start))>" : " <fades \(color.map { "to \($0)" } ?? "out") in its last \(Show.seconds(w.end - w.start))>"
                        continue
                    }
                    s += " <\(w.atStart ? (w.from == nil ? "starts with" : "from \(w.from ?? "") with") : (w.to == nil ? "ends with" : "to \(w.to ?? "") with")) \(n) \(Show.seconds(w.end - w.start))>"
                }
                out.append(s)
            }
            if list.count > limit { out.append("    … and \(list.count - limit) more, until \(Show.time(list.last?.end ?? 0)) (use from/to to see a part)") }
        }
        let beats = c.markers.filter { $0.kind == .beat }, others = c.markers.filter { $0.kind != .beat }.sorted { $0.t < $1.t }
        if !others.isEmpty { out.append("  markers: " + others.prefix(40).map { "\($0.name.isEmpty ? $0.id : "“\($0.name)”") \(Show.time($0.t))\($0.kind == .marker ? "" : " (\($0.kind.rawValue))")" }.joined(separator: ", ")) }
        if let a = beats.map(\.t).min(), let b = beats.map(\.t).max() {
            let pace = 60 * Double(beats.count - 1) / max(0.01, b - a)
            out.append("  beats: \(beats.count) markers, \(Show.span(a, b))" + (beats.count > 2 ? ", about \(Int(pace.rounded())) per minute" : ""))
        }
        if c.rangeIn != nil || c.rangeOut != nil { out.append("  range for export: \(Show.span(c.rangeIn ?? 0, c.rangeOut ?? c.duration))") }
        return out
    }

    private func media(_ p: Project) -> [String] {
        let used = Dictionary(p.comps.flatMap(\.clips).compactMap(\.media).map { ($0, 1) }, uniquingKeysWith: +)
        var out = p.media.prefix(limit).map { "  " + Summary.line($0, uses: used[$0.id] ?? 0, gone: Places.file($0, project: p.id) == nil, full: full) }
        if p.media.count > limit { out.append("  … and \(p.media.count - limit) more (list_media shows all)") }
        return out
    }

    /// "m1 “beach.mov” video 1920×1080 0:12.30 — beach, person"
    static func line(_ m: MediaItem, uses: Int, gone: Bool, full: Bool = false) -> String {
        var s = "\(m.label) \(m.kind.rawValue)"
        if m.width > 0 { s += " \(m.width)×\(m.height)" }
        if m.duration > 0 { s += ", \(Show.long(m.duration)) long" }
        if m.kind == .video { s += m.fps > 0 ? ", \(FrameRate(m.fps).name) fps" : ""; if !m.hasAudio { s += ", silent" } }
        if let b = m.bpm { s += ", \(Int(b.rounded())) bpm" }
        if let c = m.scenes, !c.isEmpty { s += ", \(Read.count(c.count + 1, "shot"))" }
        // ("unused" at the end was taken for what can go, when a clip was to be left out of the video.)
        if uses == 0 { s += ", not on the timeline" } else if full, uses > 1 { s += ", used \(uses)×" }
        if let l = m.labels, !l.isEmpty { s += " (\(l.prefix(full ? 12 : 4).joined(separator: ", ")))" }
        if gone { s += " MISSING: \(m.path)" } else if full { s += " \(m.path)" }
        if full, let n = m.notes, !n.isEmpty { s += " notes: \(n)" }
        return s
    }
}
