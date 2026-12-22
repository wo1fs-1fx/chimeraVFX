import Foundation
import VFXCore
import VFXRender

extension Op {
    static let matchLoudness = Op("match_loudness", .structure, .changes, "Makes clips equally loud, as loud as videos on the web play: it listens to each and sets its volume. Do this before mixing a voice with music", [
        Arg("clip", .clips, "Which ones; all that can be heard without it", aliases: ["clips", "id", "ids", "target"]),
        Arg("loudness", .number, "In LUFS; -14 without it, -28 for music that stays behind a voice all the time", aliases: ["lufs", "level", "target_loudness", "volume"]), .comp,
    ], aliases: ["normalize", "normalize_audio", "normalize_loudness", "normalize_volume", "level_audio", "balance_audio", "even_volume"], order: ["clip"], example: ["clip": ["c2", "c5"]], run: Loud.match)
}

/// How loud clips are, and making them alike.
enum Loud {
    /// The clips with a sound that can be heard now.
    static func heard(_ list: [Clip], _ c: Comp, _ p: Project) -> [Clip] {
        list.filter { k in
            var one = c
            one.clips = [k]
            return p.isHeard(one)
        }
    }

    /// Music that plays under others and doesn't make room for them: how loud it is there somebody chose.
    private static func isBed(_ k: Clip, _ all: [Clip]) -> Bool {
        guard k.kind == .audio, !k.effects.contains(where: { $0.enabled && $0.type == "ducking" }) else { return false }
        let under = all.filter { $0.lane != k.lane }.reduce(0.0) { $0 + max(0, min($1.end, k.end) - max($1.start, k.start)) }
        return under > k.duration / 2 && !all.contains { $0.lane == k.lane && $0.id != k.id }
    }

    static func match(_ call: Call) throws -> CommandResult {
        let before = try call.project(), f = try call.finder(before), named = call.has("clip"), target = try call.number("loudness").map { max(-60, -abs($0)) } ?? Loudness.usual
        let asked = try named ? f.editable() : f.unlocked(f.comp.clips), all = heard(asked, f.comp, before)
        guard !all.isEmpty else { throw CommandError(named ? "\(Finder.some(asked)) can't be heard." : "Nothing on the timeline can be heard.") }
        let left = named || all.count < 2 ? [] : all.filter { isBed($0, all) && !Voices.isVoice($0, f.comp, before) }, clips = all.filter { k in !left.contains { $0.id == k.id } }
        var level: [ID: Double] = [:]
        for (i, k) in clips.enumerated() {
            call.progress(Double(i) / Double(clips.count), "Listening to \(k.name)")
            level[k.id] = call.engine.tools.mixer.measure(before, comp: f.comp.id, clip: k.id).raw
        }
        // One word says little: a short piece counts together with the others of its recording.
        for k in clips where k.duration < 3 {
            let same = clips.filter { $0.media == k.media }.compactMap { o in level[o.id].map { ($0, o.duration) } }, seconds = same.reduce(0) { $0 + $1.1 }
            if seconds > 0 { level[k.id] = 10 * log10(same.reduce(0) { $0 + pow(10, $1.0 / 10) * $1.1 } / seconds) }
        }
        if !left.isEmpty { call.warn("\(Finder.some(left)) stayed as \(left.count == 1 ? "it was: it plays" : "they were: they play") under the others. Name \(left.count == 1 ? "it" : "them") in “clip”, or add the effect ducking first.") }
        let mute = clips.filter { level[$0.id] == nil }
        if !mute.isEmpty { call.warn("\(Finder.some(mute)) \(mute.count == 1 ? "is" : "are") silent.") }
        var short: [(Clip, Double)] = []
        let done: [(clip: Clip, from: Double, to: Double)] = try call.edit { p in
            var done: [(clip: Clip, from: Double, to: Double)] = []
            short = []
            for k in clips {
                guard let l = level[k.id], let now = p.comp(f.comp.id)?.clip(k.id) else { continue }
                var v = now.prop("volume")
                if v.expression != nil { call.warn("The volume of \(k.label) follows an expression, so it stayed as it was."); continue }
                let top = max(v.keys.map(\.v.number).max() ?? v.value.number, 0.01), wanted = pow(10, (target - l) / 20), g = min(wanted, 400 / top)
                if wanted > g * 1.12 { short.append((k, 20 * log10(wanted / g))) }
                func scaled(_ x: Value) -> Value { let y = x.number * g; return .number(y > 20 ? y.rounded() : (y * 10).rounded() / 10) }
                v.value = scaled(v.value)
                for i in v.keys.indices { v.keys[i].v = scaled(v.keys[i].v) }
                Edits.change(k.id, f.comp.id, in: &p) { $0.props["volume"] = v }
                done.append((k, top, top * g))
            }
            return (done, done.count == 1 ? "Match the loudness" : "Match the loudness of \(done.count) clips")
        }
        for (k, by) in short { call.warn("\(k.label) is still \(Int(by.rounded())) dB softer, as 400 % is the most: if it is a voice, the effect voiceBoost lifts it further.") }
        guard !done.isEmpty else { throw CommandError("\(Finder.some(clips)) \(clips.count == 1 ? "is" : "are") silent.") }
        return CommandResult("\(done.count == 1 ? "\(done[0].clip.label) is" : "\(done.count) clips are") as loud as \(target == Loudness.usual ? "videos on the web play (\(target.short) LUFS)" : "\(target.short) LUFS") now: \(done.prefix(12).map { "\($0.clip.id) at volume \(Int($0.to.rounded()))" }.joined(separator: ", "))\(done.count > 12 ? "…" : "").",
                             data: ["clips": .array(done.map { ["clip": .string($0.clip.id), "was_lufs": .number(((level[$0.clip.id] ?? 0) * 10).rounded() / 10), "volume": .number($0.to.rounded())] }), "short": .array(short.map { .string($0.0.id) })])
    }

    // MARK: Checking

    /// Too loud, too soft, words that get lost in the music, or nothing to hear at all.
    static func check(_ p: Project, _ c: Comp, _ tools: Tools) -> [Check.Item] {
        let all = heard(c.clips, c, p)
        guard !all.isEmpty else {
            let files = p.media.filter { $0.kind == .audio }, off = c.clips.contains { $0.muted && $0.enabled && $0.kind.hasAudio }
            guard c.duration > 3 else { return [] }
            return [Check.Item(level: .hint, text: "The video has no sound\(off ? ": what has some is muted" : ""). \(files.isEmpty ? "Music makes a big difference: add_clip with a sound file." : "The project has \(Read.list(files.prefix(4).map(\.label), "and")): add_clip puts it under the video.")",
                               fix: files.first.map { ["op": "add_clip", "project": .string(p.id), "media": .string($0.id), "at": 0, "end": "end", "fadeOut": 2] })]
        }
        let l = tools.mixer.measure(p, comp: c.id)
        guard let level = l.overall else { return [Check.Item(level: .hint, text: "The sound is silent from start to end.")] }
        // How many play at once: together they are louder than each.
        let together = all.map { k in all.filter { $0.start <= k.start && $0.end > k.start }.count }.max() ?? 1, target = (Loudness.usual - 10 * log10(Double(together))).rounded()
        func matching(_ n: Double) -> JSON { ["op": "match_loudness", "project": .string(p.id), "clip": .list(all.map(\.id)), "loudness": .number(n)] }
        var out: [Check.Item] = []
        if l.squashed > 2.5 {
            out.append(Check.Item(text: "The sound is too loud: to keep it from clipping it is pressed flat, by \(l.squashed.rounded().short) dB. Lower the “volume” of \(Finder.some(all, 4)), or let match_loudness find the right one.", clips: all.map(\.id), fix: matching(target)))
        } else if level < -24 {
            out.append(Check.Item(level: .hint, text: "The sound is soft: \(Int(level.rounded())) LUFS, where videos on the web play at \(Loudness.usual.short). match_loudness finds the right “volume”.", clips: all.map(\.id), fix: matching(target)))
        }
        let voices = all.filter { Voices.isVoice($0, c, p) }.prefix(3)
        for m in all where m.kind == .audio && !voices.contains(where: { $0.id == m.id }) && !m.effects.contains(where: { $0.enabled && $0.type == "ducking" }) {
            for v in voices where min(m.end, v.end) - max(m.start, v.start) > 1 {
                let r = max(m.start, v.start)...min(m.end, v.end, max(m.start, v.start) + 30)
                guard let a = tools.mixer.measure(p, comp: c.id, clip: v.id, r).raw, let b = tools.mixer.measure(p, comp: c.id, clip: m.id, r).raw, b > a - 7 else { continue }
                out.append(Check.Item(text: "\(m.label) is \(b > a ? "louder than" : "nearly as loud as") \(v.label), so words get lost in it. The effect ducking on \(m.id) makes room while somebody speaks.", clips: [m.id, v.id], time: r.lowerBound,
                                      fix: ["op": "add_effect", "project": .string(p.id), "clip": .string(m.id), "effect": "ducking"]))
                break
            }
        }
        return out
    }
}
