import EditCore
import EditRender
import Foundation

extension Op {
    static let soundOps: [Op] = [
        Op("match_loudness", .structure, .changes, "Evens out several clips: all become as loud as videos on the web are. Louder or quieter: set {\"volume\": 50}", [
            Arg("clip", .clips, "Which ones; all that can be heard without it", aliases: ["clips", "id", "ids", "target"]),
            Arg("loudness", .number, "In LUFS; -14 without it, -28 for music behind a voice", aliases: ["lufs", "level", "target_loudness"]), .comp,
        ], aliases: ["normalize", "normalize_audio", "normalize_loudness", "normalize_volume", "level_audio", "balance_audio", "even_volume"], order: ["clip"], example: ["clip": ["c2", "c5"]], reading: Loud.level, run: Loud.match),
        Op("duck_music", .structure, .changes, "Turns music down while somebody speaks, and up again in the pauses. Quieter all through: set {\"volume\": 50}", [
            Arg("clip", .clips, "The music; all sounds that aren't a voice without it", aliases: ["clips", "id", "ids", "target", "music"]),
            Arg("under", .text, "Who it makes room for: \"voice\" (whoever speaks), or a lane or clip", aliases: ["by", "voice", "for", "behind"]),
            Arg("amount", .number, "Decibels down; what the two recordings need without it", aliases: ["down", "db", "reduce", "reduction"]), .comp,
        ], aliases: ["duck", "duck_under_voice", "auto_duck", "duck_audio", "sidechain", "music_under_voice"], order: ["clip"], example: ["clip": "c6"], run: Loud.duck),
        Op("fit_cuts_to_beats", .structure, .changes, "Moves the cuts of the main lane to the nearest beats of the music", [
            Arg("clip", .clips, "Only where these end", aliases: ["clips", "id", "ids", "target"]), .comp,
        ], aliases: ["fit_cuts", "move_cuts_to_beats", "cuts_to_beats", "snap_cuts", "snap_to_beats", "align_cuts", "sync_cuts", "quantize"], order: ["clip"], example: [:], run: Loud.beats),
        Op("end_with_picture", .structure, .changes, "Ends music with the last picture, fading out over two seconds", [.comp],
           aliases: ["end_music", "fit_music", "trim_to_picture", "end_with_video"], example: [:], run: Loud.end),
    ]
}

/// How loud clips are, and making them alike.
enum Loud {
    /// Few recordings are called “voice”, so the files are listened to: who speaks in them is known from then on, also to the effects.
    @discardableResult static func listen(_ clips: [Clip], in c: Comp, _ p: inout Project, _ call: Call) -> [ID: Bool] {
        let files = p.heardFiles(clips, in: c).compactMap { p.item($0) }.filter { $0.spoken == nil }, lock = NSLock(), id = p.id
        var found: [ID: Bool] = [:]
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            let s = Analysis.isSpoken(files[i], project: id)
            lock.withLock {
                found[files[i].id] = s
                call.progress(0.4 * Double(found.count) / Double(files.count), "Listening to \(files[i].name)")
            }
        }
        keep(found, &p)
        return found
    }
    private static func keep(_ spoken: [ID: Bool], _ p: inout Project) { for i in p.media.indices { p.media[i].spoken = spoken[p.media[i].id] ?? p.media[i].spoken } }

    /// “volume” is how loud a clip is in percent, here as everywhere. Below 0 it can only be LUFS.
    @Sendable static func level(_ given: inout [String: JSON], _ rest: inout [String: JSON]) throws {
        guard let k = rest.keys.first(where: { Easing.key($0) == "volume" }), let v = rest[k], let set = Op.find("set") else { return }
        if given["loudness"] == nil, let n = Read.number(v), n.value < 0 || n.unit == "lufs" { (given["loudness"], rest[k]) = (v, nil); return }
        guard given["loudness"] == nil else { return }
        guard let clip = given["clip"] else {
            throw CommandError("“volume” is how loud a clip is. The same for all of them: \(Show.call("set", ["clip": "all", "set": ["volume": v]])). All of them equally loud, as videos on the web: \(Show.call("match_loudness", [:])).")
        }
        throw Detour(op: set, args: ["clip": clip, "set": ["volume": v], "comp": given["comp"] ?? .null], note: "“volume” is how loud a clip is, so it was set. match_loudness without it makes clips equally loud.")
    }

    static func match(_ call: Call) throws -> CommandResult {
        var p = try call.project()
        let named = call.has("clip"), target = try call.number("loudness").map { max(-60, -abs($0)) } ?? Loudness.usual
        let asked: [Clip], c: Comp
        do { let f = try call.finder(p); asked = try named ? f.editable() : f.unlocked(f.comp.clips); c = f.comp }
        let all = asked.filter { p.isHeard($0, in: c) }
        guard !all.isEmpty else { throw CommandError(named ? "\(Finder.some(asked)) can't be heard." : "Nothing on the timeline can be heard.") }
        let spoken = listen(all, in: c, &p, call)
        // The sound of pictures is behind music, and both are behind a voice. How loud something is there, somebody chose.
        let rank = Dictionary(uniqueKeysWithValues: all.map { ($0.id, Voices.isVoice($0, c, p) ? 2 : $0.kind == .audio ? 1 : 0) })
        let left = all.filter { k in
            !k.effects.contains { $0.enabled && $0.type == "ducking" }
                && all.filter { rank[$0.id] ?? 0 > rank[k.id] ?? 0 }.reduce(0.0) { $0 + max(0, min($1.end, k.end) - max($1.start, k.start)) } > k.duration / 2
        }
        let clips = all.filter { k in !left.contains { $0.id == k.id } }, mixer = call.engine.tools.mixer
        var level: [ID: Double] = [:]
        for (i, k) in clips.enumerated() {
            call.progress(0.4 + 0.6 * Double(i) / Double(clips.count), "Listening to \(k.name)")
            level[k.id] = mixer.measure(p, comp: c.id, clip: k.id).raw
        }
        // One word says little: a short piece counts together with the others of its recording.
        for k in clips where k.duration < 3 {
            let same = clips.filter { $0.media == k.media }.compactMap { o in level[o.id].map { ($0, o.duration) } }, seconds = same.reduce(0) { $0 + $1.1 }
            if seconds > 0 { level[k.id] = 10 * log10(same.reduce(0) { $0 + pow(10, $1.0 / 10) * $1.1 } / seconds) }
        }
        /// How many decibels are missing at 400 %, the most there is.
        func lacks(_ k: Clip) -> Double { level[k.id].map { target - $0 - 20 * log10(400 / loudest(k)) } ?? 0 }
        // A voice that is fainter than that gets help. What else is that faint is mostly noise: among other clips it stays as it was.
        let lifted = clips.filter { lacks($0) > 6 && rank[$0.id] == 2 && !$0.effects.contains { $0.enabled && $0.type == "voiceBoost" } }, boost = lifted.map { _ in p.newID("e") }
        func lift(_ p: inout Project) { for (k, e) in zip(lifted, boost) { Edits.change(k.id, c.id, in: &p) { $0.effects.append(Effect(id: e, type: "voiceBoost")) } } }
        if !lifted.isEmpty {
            lift(&p)
            for k in lifted { level[k.id] = mixer.measure(p, comp: c.id, clip: k.id).raw }
        }
        let faint = clips.contains { level[$0.id] != nil && lacks($0) <= 6 } ? clips.filter { lacks($0) > 6 } : []
        let (done, same): ([(clip: Clip, from: Double, to: Double)], [Clip]) = try call.edit { p in
            var done: [(clip: Clip, from: Double, to: Double)] = [], same: [Clip] = []
            let was = p
            keep(spoken, &p)
            lift(&p)
            for k in clips where !faint.contains(where: { $0.id == k.id }) {
                guard let l = level[k.id], let now = p.comp(c.id)?.clip(k.id) else { continue }
                var v = now.prop("volume")
                if v.expression != nil { call.warn("The volume of \(k.label) follows an expression, so it stayed as it was."); continue }
                let g = min(pow(10, (target - l) / 20), 400 / loudest(now))
                func scaled(_ x: Value) -> Value { let y = x.number * g; return .number(y > 20 ? y.rounded() : (y * 10).rounded() / 10) }
                v.value = scaled(v.value)
                for i in v.keys.indices { v.keys[i].v = scaled(v.keys[i].v) }
                if v == now.prop("volume"), !lifted.contains(where: { $0.id == k.id }) { same.append(k); continue }
                Edits.change(k.id, c.id, in: &p) { $0.props["volume"] = v; done.append((k, loudest(now), loudest($0))) }
            }
            if done.isEmpty { p = was }
            return ((done, same), done.count == 1 ? "Match the loudness" : "Match the loudness of \(done.count) clips")
        }
        guard !done.isEmpty || !same.isEmpty else {
            guard let k = clips.first(where: { level[$0.id] != nil }) else { throw CommandError("\(Finder.some(clips)) \(clips.count == 1 ? "is" : "are") silent.") }
            throw CommandError("Nothing was changed: the volume of \(k.label) follows an expression. To take that off: \(Show.call("clear_animation", ["clip": .string(k.id), "property": "volume"])).")
        }
        let short = (done.map(\.clip) + same).filter { lacks($0) > 1 }, mute = clips.filter { level[$0.id] == nil }
        if !lifted.isEmpty { call.warn("\(Finder.some(lifted)) \(lifted.count == 1 ? "was" : "were") recorded so faintly that the effect voiceBoost was added to lift \(lifted.count == 1 ? "it" : "them").") }
        // (Where all of it is as loud as it can be, the sentence itself says so.)
        let even = same.filter { lacks($0) <= 1 }, by = Set(short.map { Int(lacks($0).rounded()) }).sorted().map(String.init).joined(separator: " to ") + " dB softer than"
        if !short.isEmpty, !done.isEmpty || !even.isEmpty { call.warn("\(Finder.some(short)) \(short.count == 1 ? "is" : "are") still \(by) that, as 400 % is the most.") }
        if !done.isEmpty, !even.isEmpty { call.warn("\(Finder.some(even)) \(even.count == 1 ? "was" : "were") that loud already.") }
        if !left.isEmpty { call.warn("\(Finder.some(left)) stayed as \(left.count == 1 ? "it was: it plays" : "they were: they play") behind the others.\(left.contains { rank[$0.id] == 1 } ? " duck_music makes room for a voice." : "") To change \(left.count == 1 ? "it" : "them"), name \(left.count == 1 ? "it" : "them") alone in “clip”.") }
        if !faint.isEmpty { call.warn("\(Finder.some(faint)) \(faint.count == 1 ? "is" : "are") too faint for that, even at 400 %, and stayed as \(faint.count == 1 ? "it was" : "they were").") }
        if !mute.isEmpty { call.warn("\(Finder.some(mute)) \(mute.count == 1 ? "is" : "are") silent.") }
        func ids(_ l: [Clip]) -> JSON { .array(l.map { .string($0.id) }) }
        let goal = target == Loudness.usual ? "videos on the web play (\(target.short) LUFS)" : "\(target.short) LUFS"
        if done.isEmpty {
            let what = even.isEmpty ? "\(Finder.some(same)) \(same.count == 1 ? "has" : "have") a volume of 400 % already, which is the most, and \(same.count == 1 ? "is" : "are") still \(by) \(goal)." : "\(Finder.some(even)) \(even.count == 1 ? "is" : "are") as loud as \(goal) already."
            return CommandResult("Nothing to change: \(what)", data: ["clips": .array([]), "lifted": .array([]), "short": ids(short), "left": ids(left), "faint": ids(faint)])
        }
        // (What is far from it isn't “nearly”.)
        let low = done.map { lacks($0.clip) }.filter { $0 > 1 }, how = low.count < done.count ? "as loud as \(goal) now" : low.max() ?? 0 > 3 ? "louder now, but not as loud as \(goal)" : "nearly as loud as \(goal) now"
        return CommandResult("\(done.count == 1 ? "\(done[0].clip.label) is" : "\(done.count) clips are") \(how): \(done.prefix(12).map { "\($0.clip.id) volume \($0.from.short) → \($0.to.short) %" }.joined(separator: ", "))\(done.count > 12 ? "…" : "").",
                             data: ["clips": .array(done.map { ["clip": .string($0.clip.id), "was_lufs": .number(((level[$0.clip.id] ?? 0) * 10).rounded() / 10), "volume": .number($0.to.rounded())] }),
                                    "lifted": ids(lifted), "short": ids(short), "left": ids(left), "faint": ids(faint)])
    }

    /// The volume of a clip, or the highest of its keyframes.
    private static func loudest(_ k: Clip) -> Double { let v = k.prop("volume"); return max(v.keys.map(\.v.number).max() ?? v.value.number, 0.01) }

    // MARK: Music under a voice

    /// How much softer than a voice music is that stays behind it: 14 decibels, as in films.
    private static let behind = 14.0

    static func duck(_ call: Call) throws -> CommandResult {
        var p = try call.project()
        // ("under": "song" is the music that goes under it where no other is there. Else it is who is to be heard, whatever is in the file.)
        let f = try call.finder(p), c = f.comp, named = call.has("clip"), meant = named ? [] : call["under"].flatMap { try? f.clips($0) } ?? []
        let isSound = !meant.isEmpty && meant.allSatisfy { $0.kind == .audio && !Voices.isVoice($0, c, p) }
        var spoken = isSound ? listen(c.clips, in: c, &p, call) : [:]
        let other = c.clips.first { k in k.kind == .audio && !c.isLocked(k) && p.isHeard(k, in: c) && !Voices.isVoice(k, c, p) && !meant.contains { $0.id == k.id } }
        let own = isSound && other == nil && meant.allSatisfy { !Voices.isVoice($0, c, p) }
        if own { call.warn("“under” says who speaks. \(Read.quoted(call["under"] ?? .null)) is the music itself, so it goes down while anybody speaks.") }
        var by = try own ? "voice" : call.text("under") ?? "voice"
        if isSound, !own, let other, case let found = Voices.over(other, by: by, c, p), !meant.allSatisfy({ m in found.contains { $0.id == m.id } }) { by = meant.map(\.id).joined(separator: ", ") }
        if by == "voice", !isSound { spoken = listen(c.clips, in: c, &p, call) }
        let asked = try named ? call.finder(p).editable() : call.finder(p).unlocked(c.clips.filter { $0.kind == .audio && p.isHeard($0, in: c) && !Voices.isVoice($0, c, p) }), heard = asked.filter { p.isHeard($0, in: c) }
        // Who the others make room for stays as loud as it is.
        let over0 = by == "voice" ? heard.filter { Voices.isVoice($0, c, p) } : heard.filter { k in meant.contains { $0.id == k.id } || heard.contains { o in o.id != k.id && Voices.over(o, by: by, c, p).contains { $0.id == k.id } } }
        let list = heard.count > over0.count ? heard.filter { k in !over0.contains { $0.id == k.id } } : heard
        guard !list.isEmpty else { throw CommandError(asked.isEmpty ? "There is no music on the timeline yet: \(p.isHeard(c) ? "all that can be heard is \(Finder.some(c.clips.filter { p.isHeard($0, in: c) })). If one of these is to make room, name it in “clip”" : "nothing can be heard")." : "\(Finder.some(asked)) can't be heard.") }
        // (30 % less is not the same as down to 30 %.)
        if let n = call["amount"].flatMap(Read.number), n.unit == "%" || n.unit.isEmpty && abs(n.value) > 0 && abs(n.value) < 1, case let part = abs(n.unit == "%" ? n.value / 100 : n.value), part > 0, part < 1 {
            func down(_ x: Double) -> String { let d = max(1, (-20 * log10(x)).rounded()); return "\(d.short) dB: \(call.again(["amount": .number(d)]))" }
            throw CommandError("“amount” is in decibels. Down to \((part * 100).tidy.short)% of its loudness is \(down(part)). Down by \((part * 100).tidy.short)% is \(down(1 - part)).")
        }
        let given = try call.number("amount").map { min(60, abs($0)) }
        if list.count < heard.count { call.warn("\(Finder.some(over0)) \(over0.count == 1 ? "is who" : "are those") the others make room for, so \(over0.count == 1 ? "it" : "they") stayed as loud as before.\(isSound && !own && !["voice", "for"].contains(call.written["under"]) ? call.otherwise("If \(over0.count == 1 ? "it is" : "they are") to go down instead", Show.call("duck_music", ["project": .string(p.id), "clip": .string(over0.map(\.id).joined(separator: ", "))])) : "")") }
        var depth: [ID: Double] = [:], over: [Clip] = []
        for (i, k) in list.enumerated() {
            call.progress(0.4 + 0.6 * Double(i) / Double(list.count), "Listening to \(k.name)")
            let others = Voices.over(k, by: by, c, p)
            over += others.filter { o in !over.contains { $0.id == o.id } }
            func shared(_ o: Clip) -> Double { min(k.end, o.end) - max(k.start, o.start) }
            guard given == nil, let v = others.max(by: { shared($0) < shared($1) }), shared(v) > 0.2 else { depth[k.id] = given ?? behind; continue }
            // Half a minute of both tells how far down it has to go.
            let a = max(k.start, v.start), r = a...min(k.end, v.end, a + 30), mixer = call.engine.tools.mixer
            guard let music = mixer.measure(p, comp: c.id, clip: k.id, r).raw, let voice = mixer.measure(p, comp: c.id, clip: v.id, r).raw else { depth[k.id] = behind; continue }
            depth[k.id] = (music - voice + behind).rounded().clamped(8, 40)
        }
        // It makes room for one voice, lane or list of clips: another one takes the place of the first.
        func each(_ s: String) -> [String] { s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        let who = Set(each(by).map(Easing.key)), before = list.flatMap { k in k.effects.filter { $0.enabled && $0.type == "ducking" }.flatMap { each($0.params["by"]?.value.text ?? "voice") } }
        let lost = before.enumerated().filter { i, s in !who.contains(Easing.key(s)) && before.firstIndex(of: s) == i }.map(\.element)
        let usual = EffectRegistry.shared["ducking"]?.presets.first?.values ?? [:]
        let made: [(clip: ID, ids: [ID])] = try call.edit { p in
            keep(spoken, &p)
            for k in list {
                let e = p.newID("e")
                Edits.change(k.id, c.id, in: &p) { k in
                    if !k.effects.contains(where: { $0.type == "ducking" }) { k.effects.append(Effect(id: e, type: "ducking", params: usual.mapValues { Prop($0) })) }
                    for i in k.effects.indices where k.effects[i].type == "ducking" {
                        k.effects[i].enabled = true
                        k.effects[i].params["amount"] = Prop(.number(depth[k.id] ?? behind))
                        k.effects[i].params["by"] = by == "voice" ? nil : Prop(.text(by))
                    }
                }
            }
            return (list.map { k in (k.id, p.comp(c.id)?.clip(k.id)?.effects.filter { $0.type == "ducking" }.map(\.id) ?? []) }, "Duck \(list.count == 1 ? "“\(list[0].name)”" : "\(list.count) clips")")
        }
        let one = list.count == 1, down = list.map { "\((depth[$0.id] ?? behind).short) dB" }
        if over.isEmpty { call.warn(by == "voice" ? "Nobody speaks on the timeline yet. As soon as there is a voice, \(one ? "it makes" : "they make") room for it. (If somebody does: call the clip or its lane “Voice”, or say who in “under”.)" : "Nothing called “\(by)” can be heard yet.")
            // (Half as loud all the time is another thing, and small models take this for it.)
            let half = list.map { max(1, (loudest($0) / 2).rounded()) }
            call.warn("Until then \(one ? "it is" : "they are") as loud as before.\(Set(half).count == 1 ? " To make \(one ? "it" : "them") quieter all the time: \(Show.call("set", ["clip": .string(list.map(\.id).joined(separator: ", ")), "set": ["volume": .number(half[0])]]))." : "")")
        }
        if !lost.isEmpty {
            call.warn("It no longer makes room for \(Read.list(lost.map { $0 == "voice" ? "a voice" : "“\($0)”" })). For \(lost.count + who.count == 2 ? "both" : "all of them"): \(call.again(["under": .string((lost + each(by)).joined(separator: ", "))])).")
        }
        return CommandResult("\(one ? "\(list[0].label) goes" : "\(list.count) clips go") down by \(Set(down).count == 1 ? down[0] : down.prefix(8).joined(separator: ", ")) while \(over.isEmpty ? "somebody speaks" : "\(Finder.some(over, 6)) can be heard"), and \(list.count == 1 ? "is" : "are") back in the pauses: the effect “ducking” (\(Show.made(made))).",
                             data: ["clips": .array(list.map { ["clip": .string($0.id), "amount": .number(depth[$0.id] ?? behind)] }), "over": .array(over.map { .string($0.id) })])
    }

    // MARK: The end

    /// Beats that aren't marked yet are found first.
    static func beats(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p), clips = try call.has("clip") ? Set(f.clips().map(\.id)) : []
        guard !f.comp.lane(0).locked else { throw CommandError("The main lane is locked. Unlock it first with set_lane.") }
        guard Timeline.lane(0, of: f.comp).count > 1 else { throw CommandError("There are no cuts on the main lane yet.") }
        var found: (item: MediaItem, beats: Analysis.Beats)?
        if !f.comp.markers.contains(where: { $0.kind == .beat }) {
            call.progress(0.2, "Listening for beats")
            found = try? Analysis.music(p.music(for: f.comp), project: p.id)
            guard found != nil else { throw CommandError("There is no music with a clear beat on the timeline. Add some with add_clip, or mark the beats yourself: add_markers with \"kind\": \"beat\".") }
        }
        let ((moved, off), new): ((moved: Int, off: Int), Project) = try call.edit { p in
            if let (m, b) = found {
                if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].keep(b) }
                Timeline.markBeats(b.beats, bars: b.bars, of: m.id, in: &p)
            }
            let cuts = Timeline.fitCuts(clips, comp: f.comp.id, in: &p)
            return ((cuts, p), "Fit cuts to beats")
        }
        let c = new.comp(f.comp.id) ?? f.comp, beat = found.map { " of “\($0.item.name)” (\(Int($0.beats.bpm.rounded())) BPM)" } ?? ""
        return CommandResult((moved == 0 ? "No cut had to move\(beat.isEmpty ? "" : ": the beats\(beat) are marked now")." : "\(Read.count(moved, "cut")) moved to the nearest beat\(beat).") + (off == 0 ? "" : " \(off) \(off == 1 ? "is" : "are") on no beat: none is near enough, or the picture is too short.") + " \(Editing.called(c, new)) is \(Show.time(c.duration)) long.",
                             data: ["moved": .number(Double(moved)), "off": .number(Double(off)), "clips": .array(Timeline.lane(0, of: c).map { ["clip": .string($0.id), "start": .number($0.start.tidy), "end": .number($0.end.tidy)] })])
    }

    static func end(_ call: Call) throws -> CommandResult {
        let (list, at, hard): ([Clip], Double, [Clip]) = try call.edit { p in
            let c = try call.finder(p).comp, end = Timeline.pictureEnd(c), done = Timeline.endWithPicture(comp: c.id, in: &p).compactMap { p.comp(c.id)?.clip($0) }
            guard end > 0 else { throw CommandError("There is no picture on the timeline yet.") }
            // (Who wants it to fade out isn't told that nothing is to do while it breaks off.)
            return ((done, end, c.clips.filter { $0.kind == .audio && p.isHeard($0, in: c) && abs($0.end - end) < 0.1 && !$0.prop("volume").isAnimated && $0.prop("fadeOut").value.number == 0 }), "End with the picture")
        }
        guard !list.isEmpty else { return CommandResult("There is nothing to do: no sound goes on after the last picture, which ends at \(Show.time(at)).\(hard.isEmpty ? "" : " \(Finder.some(hard)) \(hard.count == 1 ? "ends" : "end") there without a fade. To let \(hard.count == 1 ? "it" : "them") fade out: \(Show.call("set", ["clip": .string(hard.map(\.id).joined(separator: ", ")), "set": ["fadeOut": 2]])).")", data: ["clips": .array([]), "end": .number(at.tidy)]) }
        return CommandResult("\(Finder.some(list)) \(list.count == 1 ? "ends" : "end") with the last picture at \(Show.time(at)) now, fading out over \(Read.list(Set(list.map { $0.prop("fadeOut").value.number }).sorted().map(Show.seconds))).", data: ["clips": .array(list.map { .string($0.id) }), "end": .number(at.tidy)])
    }

    // MARK: Checking

    /// Too loud, too soft, words that get lost in the music, or nothing to hear at all.
    static func check(_ p: Project, _ c: Comp, _ tools: Tools) -> [Check.Item] {
        // (What “solo” silences gets in nobody's way.)
        let some = c.clips.filter { p.isHeard($0, in: c) }, all = c.clips.contains { $0.solo && $0.enabled && $0.kind.hasAudio } ? some.filter(\.solo) : some
        guard !some.isEmpty else {
            let files = p.media.filter { $0.kind == .audio }, off = c.clips.contains { $0.muted && $0.enabled && $0.kind.hasAudio }
            guard c.duration > 3 else { return [] }
            return [Check.Item(level: .hint, text: "The video has no sound\(off ? ": what has some is muted" : ""). \(files.isEmpty ? "That is fine if none was given or wished for." : "The project has \(Read.list(files.prefix(4).map(\.label), "and")): add_clip puts it under the video.")",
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
            out.append(Check.Item(level: .hint, text: "The sound is \(all.allSatisfy { $0.prop("volume") == Prop(.number(100)) } ? "as soft as in its file\(all.count == 1 ? "" : "s")" : "soft"): \(Int(level.rounded())) LUFS, where videos on the web play at \(Loudness.usual.short). Leave it, unless louder sound was asked for; match_loudness does that.", clips: all.map(\.id)))
        }
        // People who speak one after the other should be as loud as each other.
        let talk = all.filter { Voices.isVoice($0, c, p) }.sorted { $0.start < $1.start }, row = talk.prefix(24).map { k in (clip: k, level: talk.count > 1 ? tools.mixer.measure(p, comp: c.id, clip: k.id).raw : nil) }
        for (a, b) in zip(row, row.dropFirst()) where b.clip.start > a.clip.end - 1 && b.clip.start < a.clip.end + 3 {
            guard let x = a.level, let y = b.level, abs(x - y) > 7 else { continue }
            out.append(Check.Item(text: "\(b.clip.label) is \(Int(abs(x - y).rounded())) dB \(y < x ? "softer" : "louder") than \(a.clip.label) just before it. match_loudness makes them alike.", clips: [a.clip.id, b.clip.id], time: b.clip.start,
                                  fix: ["op": "match_loudness", "project": .string(p.id), "clip": .list(talk.map(\.id))]))
            break
        }
        let voices = talk.prefix(3)
        for m in all where m.kind == .audio && !voices.contains(where: { $0.id == m.id }) && !m.effects.contains(where: { $0.enabled && $0.type == "ducking" }) {
            for v in voices where min(m.end, v.end) - max(m.start, v.start) > 1 {
                let r = max(m.start, v.start)...min(m.end, v.end, max(m.start, v.start) + 30)
                guard let a = tools.mixer.measure(p, comp: c.id, clip: v.id, r).raw, let b = tools.mixer.measure(p, comp: c.id, clip: m.id, r).raw, b > a - 7 else { continue }
                out.append(Check.Item(text: "\(m.label) is \(b > a ? "louder than" : "nearly as loud as") \(v.label), so words get lost in it. duck_music turns it down while somebody speaks.", clips: [m.id, v.id], time: r.lowerBound,
                                      fix: ["op": "duck_music", "project": .string(p.id), "clip": .string(m.id)]))
                break
            }
        }
        return out
    }
}
