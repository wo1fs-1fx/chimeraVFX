import EditCore
import EditRender
import Foundation

/// A whole montage from a song and some pictures: which part of the music, where to cut, what to show, how it moves.
enum Montage {
    /// One picture between two cuts, in seconds of the video.
    struct Shot: Equatable {
        var start: Double
        var end: Double
        /// 0 calm … 1 loud.
        var level: Double
        /// The music gets louder right here.
        var drop = false
        /// The first one of eight beats.
        var phrase = false
        var length: Double { end - start }
    }

    /// A good place in a video.
    struct Moment {
        /// Its middle, in seconds of the file.
        var t: Double
        /// How good it looks: light, contrast, sharpness.
        var score: Double
        /// How much moves, 0…1.
        var motion: Double
        /// Where the eye goes first, for those that got a closer look.
        var focus: [Double]?
    }

    // MARK: Rhythm

    /// Beats that are neither too fast to cut on nor too slow to feel.
    static func grid(_ beats: [Double], bars: [Double]) -> [Double] {
        guard beats.count > 3 else { return beats }
        let gap = median(beats)
        if gap < 0.36 {
            // Every other one, starting on a bar.
            let first = bars.first.flatMap { b in beats.firstIndex { abs($0 - b) < gap * 0.3 } } ?? 0
            return beats.enumerated().filter { ($0.offset - first) % 2 == 0 }.map(\.element)
        }
        if gap > 0.86 {
            let between = zip(beats, beats.dropFirst()).map { (a: Double, b: Double) in (a + b) / 2 }
            return (beats + between).sorted()
        }
        return beats
    }

    private static func median(_ b: [Double]) -> Double { let d = zip(b.dropFirst(), b).map { $0 - $1 }.sorted(); return d.isEmpty ? 0.5 : d[d.count / 2] }

    /// Beats all through a stretch of the music, also where none were heard (a quiet start, a break).
    static func filled(_ beats: [Double], from: Double, to: Double) -> [Double] {
        guard beats.count > 1 else { return stride(from: from, through: to, by: 0.5).map { $0 } }
        let gap = median(beats)
        var out: [Double] = []
        for b in beats {
            if let l = out.last, b - l > gap * 1.6 {
                let n = max(1, Int(((b - l) / gap).rounded())), step = (b - l) / Double(n)
                for i in 1..<max(2, n) where i < n { out.append(l + step * Double(i)) }
            }
            out.append(b)
        }
        while let f = out.first, f - gap > from - gap * 0.25 { out.insert(f - gap, at: 0) }
        while let l = out.last, l + gap < to + gap * 0.25 { out.append(l + gap) }
        return out.filter { $0 > from - gap * 0.25 && $0 < to + gap * 0.25 }
    }

    /// The part of a song that carries a video of some length best: it starts on a bar, and it is loud or gets loud soon.
    static func window(_ length: Double, of total: Double, starts: [Double], energy: Energy?) -> Double {
        guard total > length + 1, let e = energy, !e.curve.isEmpty else { return starts.first.map { $0 < 2 ? $0 : 0 } ?? 0 }
        func mean(_ a: Double, _ b: Double) -> Double {
            let i = Int(a * 4).clamped(0, e.curve.count - 1), j = Int(b * 4).clamped(i, e.curve.count - 1), part = e.curve[i...j]
            return part.reduce(0, +) / Double(part.count)
        }
        // (All of the length that was asked for has to be there from it.)
        let places = starts.filter { $0 + length <= total + 0.001 }
        guard !places.isEmpty else { return 0 }
        func worth(_ t: Double) -> Double {
            let third = length / 3, rise = (mean(t + third, t + length) - mean(t, t + third)).clamped(-0.4, 0.4)
            // Of two that are as good the earlier one: songs are known by their beginnings.
            return mean(t, t + length) + rise * 0.35 - (mean(t, min(t + 1, total)) < 0.08 ? 0.3 : 0) - t / total * 0.04
        }
        return places.max { worth($0) < worth($1) } ?? 0
    }

    /// Cuts between two moments of the music, always on a beat: few long shots where it is calm, more where it is loud.
    /// `slow` 1, 2… makes all of it calmer, for when there is little to show.
    static func shots(grid: [Double], bars: [Double], from: Double, to: Double, every: Int?, energy: Energy?, slow: Int = 0) -> [Shot] {
        let b = filled(grid, from: from, to: to)
        guard b.count > 1 else { return [Shot(start: 0, end: to - from, level: 0.6)] }
        let gap = median(b), bar = bars.first { $0 > from - gap * 0.3 } ?? from
        let zero = b.indices.min { abs(b[$0] - bar) < abs(b[$1] - bar) } ?? 0
        func level(_ i: Int) -> Double {
            guard let e = energy else { return 0.6 }
            // Looks ahead over the next beats: a cut announces what comes.
            let v = (0..<4).map { e.level(at: b[i] + Double($0) * gap + 0.05) }
            return v.reduce(0, +) / 4
        }
        // Places in a phrase of eight beats where it cuts, from calm to loud.
        let patterns: [Set<Int>] = [[0], [0, 4], [0, 4, 6], [0, 2, 4, 5, 6]]
        var out: [Shot] = [], start = from, now = level(0), last = -1
        var first = (drop: false, phrase: true)
        for i in b.indices.dropFirst() where b[i] < to - 0.3 {
            let l = level(i), at = ((i - zero) % 8 + 8) % 8, before = level(max(0, i - 4))
            let drop = energy != nil && l > 0.74 && before < 0.6 && at % 2 == 0 && i - last > 8
            let loud = l > 0.74 ? 3 : (l > 0.45 ? 2 : 1), row = patterns[max(0, loud - slow)]
            let cut = every.map { ((i - zero) % $0 + $0) % $0 == 0 } ?? (row.contains(at) || drop)
            guard cut, b[i] - start >= 0.34 else { continue }
            out.append(Shot(start: start - from, end: b[i] - from, level: now, drop: first.drop, phrase: first.phrase))
            start = b[i]
            now = l
            first = (drop, at == 0)
            if drop { last = i }
        }
        // What is left over at the end is too short for a picture of its own.
        if to - start < 0.5, let l = out.popLast() { start = l.start + from; now = l.level; first = (l.drop, l.phrase) }
        out.append(Shot(start: start - from, end: to - from, level: now, drop: first.drop, phrase: first.phrase))
        return out
    }

    /// Even cuts without music.
    static func even(_ length: Double, _ n: Int) -> [Shot] { (0..<max(1, n)).map { Shot(start: length * Double($0) / Double(n), end: length * Double($0 + 1) / Double(n), level: 0.5) } }

    /// Which of `n` files each shot shows: all of them as they come, then every other one first, so that it doesn't feel like a loop. Two go by turns,
    /// and so do those whose order was said.
    static func order(_ n: Int, _ count: Int, said: Bool = false) -> [Int] {
        guard n > 0 else { return [] }
        if said || n == 2 { return (0..<count).map { $0 % n } }
        var out: [Int] = []
        while out.count < count {
            var row = (out.count / n) % 2 == 0 ? Array(0..<n) : Array(stride(from: 1, to: n, by: 2)) + Array(stride(from: 0, to: n, by: 2))
            if n > 2, row[0] == out.last { row.swapAt(0, 1) }
            out += row
        }
        return Array(out.prefix(count))
    }

    // MARK: Moments

    /// Good places in a video, by looking at small frames all over it. Also says where it cuts, when it does.
    static func look(_ m: MediaItem, project: ID, tools: Tools, until end: Date) -> (moments: [Moment], cuts: [Double]) {
        let edge = min(0.4, m.duration * 0.06), n = max(3, min(18, Int(m.duration / 0.7)))
        var seen: [(t: Double, a: Glance, move: Double)] = []
        for i in 0..<n where Date() < end {
            let t = edge + (Double(i) + 0.5) / Double(n) * (m.duration - 2 * edge)
            guard let a = (try? tools.picture(of: m, project: project, at: t, side: 160)).flatMap({ Glance($0) }) else { continue }
            let b = (try? tools.picture(of: m, project: project, at: min(m.duration - 0.05, t + 0.2), side: 160)).flatMap { Glance($0) }
            seen.append((t, a, b.map { a.change(to: $0) } ?? 0))
        }
        guard !seen.isEmpty else { return ([], m.scenes ?? []) }
        let sharp = max(1e-6, seen.map(\.a.detail).max() ?? 1), lively = max(0.004, seen.map(\.move).max() ?? 1)
        var list = seen.map { s -> Moment in
            let off = (s.a.mean - 0.46) / 0.46, light = 1 - min(1, off * off * 1.3), contrast = min(1, s.a.spread / 0.2)
            var v = 0.35 * light + 0.25 * contrast + 0.4 * (s.a.detail / sharp)
            // Everything changes at once: the camera is being swung around, or it cuts there.
            if s.move > 0.16 { v -= 0.35 }
            if s.a.brightest < 0.08 { v -= 1 }
            return Moment(t: s.t, score: v, motion: min(1, s.move / lively))
        }
        // The best few get a closer look: a face or a good composition counts for more than fine structure.
        let few = list.indices.sorted { list[$0].score > list[$1].score }.prefix(min(6, 2 + Int(m.duration / 6)))
        for i in few where Date() < end {
            guard let p = try? tools.picture(of: m, project: project, at: list[i].t, side: 640) else { continue }
            let s = Analysis.see(p), looks = ((s.appeal ?? 0.5) - 0.5) * 0.6
            list[i].score += looks + (s.faces > 0 ? 0.25 : s.people > 0 ? 0.15 : 0) - (s.sharpness < 0.25 ? 0.25 : 0)
            list[i].focus = s.focus
        }
        var cuts = m.scenes ?? []
        // Only files that seem to be edited already are searched for their cuts, which takes longer.
        if m.scenes == nil, Date() < end, zip(seen, seen.dropFirst()).contains(where: { $0.a.change(to: $1.a) > 0.22 }) { cuts = (try? Analysis.scenes(m, project: project)) ?? [] }
        return (list, cuts)
    }

    /// Where a shot of some length starts in a video: around the best moment that isn't used yet, not over a cut, livelier when it is loud.
    static func pick(_ length: Double, in duration: Double, _ moments: [Moment], cuts: [Double], used: [ClosedRange<Double>], level: Double, spare: Double) -> Double {
        let most = max(0, duration - length)
        // Room for transitions on both sides, when there is.
        let lo = min(spare, most / 2), hi = max(lo, most - spare)
        let list = moments.isEmpty ? (0..<8).map { Moment(t: (Double($0) + 0.5) / 8 * duration, score: 0.5, motion: 0.5) } : moments
        var best = (at: ((lo + hi) / 2), worth: -Double.infinity)
        for m in list {
            var a = (m.t - length * 0.45).clamped(lo, hi)
            if let c = cuts.first(where: { $0 > a + 0.02 && $0 < a + length - 0.02 }) {
                // Beside the cut, on the side the moment is on.
                a = m.t < c ? c - length - 0.04 : c + 0.04
                if a < 0 || a > most || cuts.contains(where: { $0 > a + 0.02 && $0 < a + length - 0.02 }) { continue }
            }
            let over = used.reduce(0.0) { $0 + max(0, min(a + length, $1.upperBound) - max(a, $1.lowerBound)) } / length
            // The very first good moments before later ones: videos are told in their order.
            let worth = m.score + (1 - abs(m.motion - level)) * 0.3 - over * 2.5 - m.t / max(1, duration) * 0.05
            if worth > best.worth { best = (a, worth) }
        }
        return best.at.clamped(0, most)
    }

    // MARK: The command

    /// It is made on the main lane of the video. Who has another place in mind would lose what is there, or look for it where it isn't.
    private static func placed(_ call: Call, _ p: Project) throws {
        let main = Timeline.lane(0, of: p.mainComp), over = try call.flag("replace") ?? false, groups = ["comp", "composition", "compid", "compname", "group", "groupid", "groupname"]
        func said(_ names: [String]) -> JSON? { call.rest.first { names.contains(Easing.key($0.key)) }?.value }
        var place: String?
        if let w = said(groups)?.text {
            if [p.main, p.mainComp.name, "main", "video", "timeline"].contains(where: { Easing.key($0) == Easing.key(w) }) { _ = call.takeRest { groups.contains(Easing.key($0)) } } else {
                place = "inside of “\((p.comp(w) ?? p.comps.flatMap(\.clips).first { $0.id == w }.flatMap { p.comp($0.comp) })?.name ?? w)”"
            }
        }
        if place == nil, over {
            if let v = said(["clip", "clipid", "clipname", "target"]), case let named = try call.finder(p).clips(v).filter({ $0.kind != .audio }), !named.isEmpty {
                if !main.allSatisfy({ k in named.contains { $0.id == k.id } }) { place = "in place of only \(Finder.some(named, 4))" }
            } else if let n = said(["lane", "track"]).flatMap(Read.number)?.value, n != 0 { place = "on lane \(n.short)" } else if let v = said(["at", "start", "starttime"]), let t = TimeText.read(v, rate: p.mainComp.rate, length: p.mainComp.duration), t > 0 { place = "at \(Show.time(t))" }
        }
        guard let place else { return }
        let ways = main.isEmpty ? "On the main lane: \(call.again([:]))." : "After all that is on the main lane: \(call.again(["replace": false])). In place of all of it (\(Finder.some(main, 5))): \(call.again(["replace": true]))."
        throw CommandError("Nothing was changed: cut_to_beat can't make a montage \(place). \(ways)")
    }

    static func make(_ call: Call) throws -> CommandResult {
        let before = try call.project(), f = try call.finder(before), tools = call.engine.tools
        try placed(call, before)
        // The music.
        var song = try call["music"].map { j -> MediaItem in
            // A clip on the timeline stands for its file.
            if let s = j.text, let k = before.mainComp.clip(s), let m = before.item(k.media) { return m }
            let m = try Media.sources(j, call, f)
            guard m.count == 1 else { throw CommandError("“music” is one file: \(Read.quoted(j)) is \(m.count).") }
            return m[0]
        }
        let listed = try call["media"].map { try Media.sources($0, call, f, clips: true) }
        // "m1, m2, m1": one after the other, over and over, as it is written there. A folder and "all" say no order.
        let said = listed.map { l in l.count > 1 && call["media"].map(Call.unpacked)?.strings?.count == l.count } ?? false
        let named = listed.map { said ? $0 : $0.reduce(into: [MediaItem]()) { l, m in if !l.contains(where: { $0.path == m.path }) { l.append(m) } } }
        // A folder with pictures and a song, or both in one list: that is the music.
        if song == nil { song = named?.filter { $0.kind == .audio }.max { $0.duration < $1.duration } }
        if song == nil {
            let used = before.mainComp.clips.filter { $0.kind == .audio }.max { $0.duration < $1.duration }.flatMap { before.item($0.media) }, all = before.media.filter { $0.kind == .audio }
            song = used ?? (all.count == 1 ? all[0] : all.max { $0.duration < $1.duration })
            if all.count > 1, used == nil, let s = song { call.warn("No “music” was named; “\(s.name)” is the longest sound in the project.") }
        }
        if let s = song, s.kind != .audio, !s.hasAudio { throw CommandError("\(s.label) has no sound. “music” is a sound file.") }
        // What it shows.
        var items = named ?? before.media
        // (Files that aren't in the project yet have no id.)
        func isSong(_ m: MediaItem) -> Bool { song.map { m.path == $0.path } ?? false }
        let sounds = items.filter { $0.kind == .audio }
        items = items.filter { $0.kind != .audio && !isSong($0) }
        // Only the song was named: then all there is to see is meant.
        if items.isEmpty, call.has("media"), case let all = before.media.filter({ $0.kind != .audio && !isSong($0) }), !all.isEmpty {
            items = all
            call.warn("“media” is what the montage shows, and only sound was named there. All \(Read.count(all.count, "picture")) of the project were taken.")
        }
        let idle = before.media.filter { m in m.kind != .audio && !isSong(m) && !items.contains { $0.path == m.path } }
        if call.has("media"), !idle.isEmpty, items.count < 4 { call.warn("It only shows what “media” names. The project also has \(Read.list(idle.prefix(8).map(\.label))). For a montage of all of them: \(Show.call("cut_to_beat", ["project": .string(before.id), "replace": true])).") }
        if call.has("media"), case let deaf = sounds.filter({ !isSong($0) }), !deaf.isEmpty { call.warn("\(Read.list(deaf.map { "“\($0.name)”" })) \(deaf.count == 1 ? "is" : "are") sound and can't be shown.") }
        guard !items.isEmpty else { throw CommandError("There are no videos or pictures to show. Bring some in with import_media, or name files in “media”.") }

        var notes: [String] = [], energy: Energy?, beats: [Double] = [], bars: [Double] = []
        if let s = song {
            call.progress(0.02, "Listening to \(s.name)")
            do {
                let b = try Analysis.beats(s, project: before.id)
                beats = b.beats; bars = b.bars
                song?.keep(b)
                if !b.found { notes.append("“\(s.name)” has no beat that can be followed, so it cuts evenly.") }
            } catch { if let known = s.beats, known.count > 3 { beats = known; bars = s.bars ?? [] } else { call.warn("The beat of “\(s.name)” could not be found (\(Show.error(error))), so it cuts evenly.") } }
            energy = try? Energy(s, project: before.id)
            if beats.count < 8 { beats = [] }
        }
        // How long it gets: about two seconds for each picture, a bit more of videos.
        let natural = items.reduce(0.0) { $0 + ($1.kind == .image ? 1.9 : min(5, max(1.5, $1.duration * 0.4))) }
        let asked = try f.length("duration"), total = song.map { $0.duration > 0 ? $0.duration : 600 } ?? 600
        var length = asked ?? natural.clamped(8, 40)
        if length > total + 0.05 { if asked != nil { call.warn("The music is only \(Show.time(total)) long, so the montage is too.") }; length = total }
        let everyText = try call.text("beats").map { Easing.key($0) }
        let every: Int? = try everyText.flatMap { t in
            if ["energy", "auto", "music", "default"].contains(t) { return nil }
            if ["beat", "everybeat"].contains(t) { return 1 }
            let bar = bars.count > 1 && beats.count > 1 ? max(2, Int(((bars[1] - bars[0]) / median(beats)).rounded())) : 4
            if ["bar", "everybar", "measure", "bars", "downbeat", "downbeats"].contains(t) { return bar }
            if t.contains("other") || t.contains("second") { return 2 }
            let words = ["one": 1, "two": 2, "three": 3, "four": 4, "six": 6, "eight": 8, "sixteen": 16], raw = call["beats"]?.text?.lowercased() ?? "", said = Op.words(raw).lazy.compactMap { words[$0] }.first
            // "2.0" is two of them and no twenty, and "2 bars" as many as two bars have.
            let digits = raw.range(of: #"-?\d+([.,]\d+)?"#, options: .regularExpression), first = digits.flatMap { Double(raw[$0].replacingOccurrences(of: ",", with: ".")) } ?? said.map(Double.init)
            let much = first.map { $0 * (raw.contains("bar") || raw.contains("measure") ? Double(bar) : 1) }, n = much.flatMap { $0 > 0 && $0 < 100 ? max(1, Int($0.rounded())) : nil } ?? 0
            if let much, n > 0, abs(much - Double(n)) > 0.01 { call.warn("“beats” counts whole beats, so \(Read.quoted(call["beats"] ?? .null)) was read as \(n).") }
            else if let digits, n > 0, raw[digits.upperBound...].contains(where: \.isNumber) { call.warn("“beats” is one number, so \(Read.quoted(call["beats"] ?? .null)) was read as \(n).") }
            guard (1...32).contains(n) else { throw CommandError("“beats” is a number from 1 to 32, or \"energy\", not \(call["beats"].map(Read.quoted) ?? "").") }
            return n
        }
        let grid = every == nil ? Montage.grid(beats, bars: bars) : beats
        if bars.isEmpty, let g = grid.first { bars = stride(from: 0, to: grid.count, by: 4).map { grid[$0] }; if bars.isEmpty { bars = [g] } }
        var start: Double?
        if let j = call["music_start"], !["best", "auto"].contains(Easing.key(j.text ?? "")) {
            guard let t = TimeText.read(j, rate: before.mainComp.rate, length: total), t >= 0, t < total - 1 else { throw CommandError("“music_start” is a second of the song (\(Show.time(total)) long), not \(Read.quoted(j)).") }
            // A hair beside the beat would be off all the way.
            start = grid.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) < 0.3 ? $0 : nil } ?? t
        }
        // Fewer cuts when there is little to show.
        func room(_ m: MediaItem) -> Double { m.kind == .image ? 1.6 : max(1, m.duration / 1.6) }
        let enough = max(2, items.reduce(0) { $0 + room($1) } * 1.35)
        func cuts(_ length: Double, _ every: Int?) -> (from: Double, to: Double, shots: [Shot]) {
            let grid = every == nil ? grid : beats, from = start ?? (grid.isEmpty ? 0 : window(length, of: total, starts: bars, energy: energy))
            var to = min(total, from + length), shots: [Shot] = []
            // It ends on a beat as well, unless the song ends there.
            if let e = grid.min(by: { abs($0 - to) < abs($1 - to) }), abs(e - to) < 1.2, e - from > 2, to < total - 0.3 { to = e }
            // Without a song a beat is half a second, and every file has its turn if there is that much for each.
            let evenly = every.map { Double($0) / 2 } ?? 2.1, turns = every == nil ? min(items.count, Int((to - from) * 2)) : 1
            for slow in 0...3 {
                shots = grid.isEmpty ? even(to - from, max(1, turns, Int(((to - from) / evenly).rounded()))) : self.shots(grid: grid, bars: bars, from: from, to: to, every: every, energy: energy, slow: slow)
                if every != nil || grid.isEmpty || Double(shots.count) <= enough { break }
            }
            return (from, to, shots)
        }
        let (from, _, shots) = cuts(length, every)

        // Which part of each video.
        let videos = items.filter { $0.kind == .video && $0.duration > 0 }, until = Date().addingTimeInterval(min(40, 8 + Double(videos.count) * 2))
        final class Count: @unchecked Sendable { var n = 0; let lock = NSLock(); func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n } }
        let count = Count(), all = Double(max(1, videos.count)), project = before.id
        let looks = Tools.parallel(videos, width: 3) { m -> (String, (moments: [Moment], cuts: [Double])) in
            let r = look(m, project: project, tools: tools, until: until)
            call.progress(0.1 + 0.8 * Double(count.next()) / all, "Looking for good moments in \(m.name)")
            return (m.path, r)
        }
        let known = Dictionary(looks, uniquingKeysWith: { a, _ in a })
        if !videos.isEmpty, known.values.allSatisfy({ $0.moments.isEmpty }) { notes.append("The videos could not be looked at, so evenly spread parts of them were used.") }

        var change = try call.text("transition"), style = call["look"]
        // "look": "crossfade" is no look. (“Vhs” is what an effect is really called, and that lies over all of it.)
        if let w = style?.text, Words.look(w) == nil, let d = Words.known(w, [.transition]), Effects.isCalled(d, w) || !(Effects.effect(for: w).map { Effects.isCalled($0, w) } ?? false) {
            call.warn("“\(w)” is a transition and no look, so \(change == nil ? "it was put between the shots" : "it was ignored").")
            (change, style) = (change ?? d.id, nil)
        }
        // "glitch at every second cut", or "transition_every": 2.
        var nth = 1
        func often(_ words: [String]) -> Int? { words.lazy.compactMap { ["other": 2, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4][$0] ?? Int($0) }.first?.clamped(1, 50) }
        if let w = change, let r = w.range(of: #"[,(]?\s*\b(at|on|for)?\s*(every|each)\b.*"#, options: [.regularExpression, .caseInsensitive]) {
            nth = often(Op.words(String(w[r]))) ?? 1
            change = String(w[..<r.lowerBound])
        }
        if let s = try call.text("transition_every") {
            if let n = Read.number(.string(s)).map({ Int($0.value.rounded()).clamped(1, 50) }) ?? often(Op.words(s)) { nth = n } else if !["all", "every", "each", "every cut", "all cuts"].contains(s.lowercased()) { throw CommandError("“transition_every” is a number: 2 for every second cut, not \(Read.quoted(.string(s))).") }
            if change == nil { call.warn("“transition_every” was left out: it says at which cuts the “transition” is, and there is none.") }
        }
        let cut = try change.flatMap { ["", "none", "no", "cut", "cuts"].contains($0.lowercased()) ? nil : $0 }.map { try Transitions.def($0) }
        // (Who asks for "none" wants none.)
        let accent = change == nil ? EffectRegistry.shared["flashCut"] : nil
        let wanted = try call.names("motion"), motions = Motion.named(wanted), still = !wanted.isEmpty && motions.isEmpty
        for n in motions { _ = try Motion.preset(n) }
        let grade = try style.flatMap { ["none", ""].contains($0.text?.lowercased() ?? "-") ? Optional<JSON>.none : $0 }.map { try Effects.over($0, call) }
        let shape = try call.choice("fit", ["crop", "blur"], also: ["fill": "crop", "cover": "crop", "fit": "blur", "contain": "blur", "whole": "blur"])
        // Clips that were made to fill the frame before are cropped again.
        let main = Timeline.lane(0, of: before.mainComp), filled = shape == nil && main.contains { $0.fit == .fill } && !main.contains { Structure.hasBars($0, before, before.mainComp) }
        /// A little cropping is fine; more than a third off would lose the subject, unless it is asked for.
        func crops(_ m: MediaItem, _ c: Comp) -> Bool {
            let n = Geometry.fitted(Double(m.width), Double(m.height), .fit, in: c.size), share = min(n.x / c.size.x, n.y / c.size.y)
            return share < 0.97 && (shape == "crop" || filled || share > 0.62 && shape == nil)
        }
        let cropped = items.filter { $0.kind == .image && crops($0, before.mainComp) }
        let stills = Dictionary(Tools.parallel(cropped, width: 3) { m in (m.path, (try? tools.picture(of: m, project: project, at: 0)).map(Analysis.focus)) }) { a, _ in a }
        let speed = try call["speed"].map { try Setter.speed($0, note: call.warn) } ?? 1, sound = try call.flag("keep_sound") ?? false, wish = try call.flag("replace"), mine = Set((items + [song].compactMap { $0 }).map(\.path))
        /// The files as they are, one after the other: whoever put them there meant them for this.
        func isRaw(_ c: Comp, _ p: Project) -> Bool {
            return c.clips.allSatisfy { k in
                guard let m = p.item(k.media), mine.contains(m.path) else { return false }
                return k.realEffects.isEmpty && k.masks.isEmpty && k.transitionIn == nil && k.transitionOut == nil && k.speed == 1 && !k.props.values.contains(where: \.isAnimated) && (m.kind == .audio || k.props.isEmpty) && (m.kind == .image || m.kind == .audio && k.sourceIn < 0.05 || abs(k.sourceDuration - m.duration) < 0.1)
            }
        }
        /// Shots of a montage before this one, or clips that were named to be cut: only cut and moved, so nobody's work is lost.
        let meant = Set(call["media"]?.strings ?? [])
        func isDraft(_ main: [Clip], _ p: Project) -> Bool {
            let made = p.log.contains { $0.what.hasPrefix("Montage") }
            return !main.isEmpty && main.allSatisfy { k in
                guard let m = p.item(k.media), mine.contains(m.path), made || meant.contains(k.id) else { return false }
                return k.realEffects.isEmpty && k.masks.isEmpty && Set(k.props.keys).isSubset(of: ["scale", "position", "rotation", "opacity"])
            }
        }
        /// Where the cuts are, in whole frames counted from the start, so rounding never adds up.
        func marks(_ shots: [Shot]) -> [Double] { shots.map { before.mainComp.snapToFrame($0.start) } + [before.mainComp.snapToFrame(shots.last?.end ?? 0)] }
        /// Which file each shot shows. Too short for its shot: another one that is long enough, if there is, and first of all one that wasn't seen yet.
        /// But each is shown once, if half its speed is enough for that.
        func picks(_ shots: [Shot]) -> [Int] {
            let at = marks(shots), order = Montage.order(items.count, shots.count, said: said)
            var had: Set<Int> = [], last = -1
            return shots.indices.map { i in
                let need = (at[i + 1] - at[i]) * speed, n = order[i], m = items[n]
                let isShort = m.kind == .video && m.duration < need + 0.1 && (had.contains(n) || m.duration < need * 0.5 + before.mainComp.frame)
                if isShort || had.contains(n) {
                    let others = (1..<max(1, items.count)).map { (n + $0) % items.count }.filter { items[$0].kind == .image || items[$0].duration >= need + 0.1 }
                    let new = others.first { !had.contains($0) }, other = others.first { $0 != last }
                    last = new ?? (isShort || n == last ? other : nil) ?? (isShort ? others.first : nil) ?? n
                } else { last = n }
                had.insert(last)
                return last
            }
        }
        call.progress(0.95, "Putting it together")
        // Another song makes room for this one. What somebody says doesn't.
        let tunes = song == nil ? [] : Set(before.mainComp.clips.filter { $0.kind == .audio }.compactMap { before.item($0.media) }.filter { m in isSong(m) || !Analysis.isSpoken(m, project: before.id) }.map(\.path))
        func names(_ list: [Clip], _ c: Comp, _ most: Int = 4) -> String {
            let all = Titles.grouped(list, c).map(\.name)
            return all.count > most ? "\(all.prefix(most - 1).joined(separator: ", ")) and \(all.count - most + 1) more" : Read.list(all)
        }

        let r: (ids: [ID], music: ID?, base: Double, markers: Int, joins: Int, project: Project) = try call.edit { p in
            // (What is locked is to stay.)
            let old = p.mainComp, main = Timeline.lane(0, of: old), e = old.frame
            try Finder.open(0, old, p)
            let raw = wish == nil && !old.clips.isEmpty && !old.clips.contains(where: old.isLocked) && isRaw(old, p)
            // Cut again, now to the music: nobody wants to see the same files a second time after the first.
            let again = wish == nil && !raw && !main.contains(where: \.locked) && isDraft(main, p), replace = wish ?? (raw || again)
            // What makes room: the main lane with all that is linked to it, the music when there is a song now, a look when another or none is wanted.
            let linked = Timeline.linked(Set(main.map(\.id)), in: old), long = min(10, old.duration / 2)
            let gone = old.clips.filter { k in
                if wish == nil, old.isLocked(k) { return false }
                if raw || linked.contains(k.id) { return true }
                if k.kind == .audio, let m = p.item(k.media), tunes.contains(m.path) { return isSong(m) || k.duration > long }
                return style != nil && k.kind == .adjustment && k.effects.count == 1 && [ChimeraFX.effect, grade?.put.name].contains(k.effects[0].type)
            }
            let out = Set(gone.map(\.id)), more = gone.filter { k in !main.contains { $0.id == k.id } }, rest = old.clips.filter { !out.contains($0.id) }
            if replace {
                let shut = gone.filter(old.isLocked)
                if !shut.isEmpty { throw CommandError("\(Finder.some(shut)) \(shut.count == 1 ? "is" : "are") locked, so this montage can't take \(shut.count == 1 ? "its" : "their") place. With \"replace\": false it comes after all there is. Or unlock \(shut.count == 1 ? "it" : "them"): \(Finder(project: p, comp: old, open: nil, call: call).unlock(shut)).") }
                let seen = Evaluator(project: p, comp: old)
                _ = p.edit(old.id) { $0.part(from: out, seen) }
                Timeline.remove(out, comp: old.id, in: &p)
                if song != nil { p.mainComp.markers.removeAll { $0.kind == .beat } }
                let stayed = rest.isEmpty ? "" : "; \(names(rest, old)) stayed"
                if raw, main.isEmpty {} else if raw { call.warn("The timeline only had these files as they are, uncut, so the montage took their place. With \"replace\": false it comes after them.") } else if again {
                    call.warn("The main lane only had cuts of these files, so this montage took their place\(more.isEmpty ? "" : " and that of \(names(more, old))")\(stayed). With \"replace\": false it comes after them.")
                } else if !gone.isEmpty { call.warn("This montage took the place of \(names(main + more, old, 14))\(stayed).") }
            }
            // Three clips of three seconds each, and behind them a montage of the same three files: nobody asked for that, but more than one thing can be meant.
            if wish == nil, !raw, !again, !main.isEmpty, main.allSatisfy({ k in p.item(k.media).map { mine.contains($0.path) } ?? false }) {
                let one = main.count == 1, also = more.filter { k in !(p.item(k.media).map(isSong) ?? false) }, too = also.isEmpty ? "" : " It takes the place of \(names(also, old)), too."
                let tune = song.flatMap { s -> JSON? in
                    if p.mainComp.clips.contains(where: { $0.kind == .audio && p.item($0.media)?.path == s.path }) { return .none }
                    return p.media.first { $0.path == s.path }.map { .string($0.id) } ?? call["music"] ?? .string(s.path)
                }
                // (A song is mostly longer than the pictures.)
                let long = (song?.duration ?? 0) > Edits.pictureEnd(p.mainComp) + 0.1
                let under = tune.map { t in " For only the music under \(one ? "it" : "them"): \(Show.call("add_clip", .object((["project": .string(p.id), "media": t, "end": long ? "end" : nil] as [String: JSON?]).compactMapValues { $0 })))." } ?? ""
                throw CommandError("\(Finder.some(main, 4)) on the main lane \(one ? "is" : "are") from the same files, so all of it would be seen twice.\(under) For a montage in \(one ? "its" : "their") place: \(call.again(["replace": true])).\(too) With \"replace\": false it comes after \(one ? "it" : "them").")
            }
            let c = p.mainComp, base = replace ? 0 : Edits.pictureEnd(c)
            if base > 0 { call.warn("The main lane had \(Read.count(main.count, "clip")) already; the montage comes after them, at \(Show.time(base)). With \"replace\": true it takes their place.") }
            let stock = items.map { Edits.media($0, in: &p) }
            var used: [ID: [ClosedRange<Double>]] = [:], times: [ID: Int] = [:], ids: [ID] = [], row: [Clip] = []
            let at = marks(shots), show = picks(shots)
            for (i, s) in shots.enumerated() {
                let d = at[i + 1] - at[i], need = d * speed, m = stock[show[i]]
                guard d > c.frame * 0.5 else { continue }
                var k = Edits.clip(m, id: p.newID("c"), c)
                k.duration = d
                k.muted = !sound
                let turn = times[m.id] ?? 0
                times[m.id] = turn + 1
                if m.kind == .video {
                    let info = known[m.path], had = used[m.id] ?? []
                    k.speed = m.duration < need ? min(speed, max(0.2, (m.duration - c.frame) / d)) : speed
                    k.sourceIn = pick(d * k.speed, in: m.duration, info?.moments ?? [], cuts: info?.cuts ?? m.scenes ?? [], used: had, level: s.level, spare: cut == nil && accent == nil ? 0 : 0.35)
                    used[m.id] = had + [k.sourceIn...(k.sourceIn + d * k.speed)]
                    if k.speed < 1 { k.slowMotion = .opticalFlow }
                }
                if crops(m, c) { k.fit = .fill }
                if motions.isEmpty, !still { move(&k, s, turn: turn + i, c) }
                if k.fit == .fill {
                    // What the eye goes to stays in the frame; in a video that is known for its best moments.
                    let middle = k.sourceIn + d * k.speed / 2, near = known[m.path]?.moments.filter { $0.focus != nil && abs($0.t - middle) < d * k.speed / 2 + 1 }.min { abs($0.t - middle) < abs($1.t - middle) }
                    if let at = m.kind == .image ? stills[m.path] ?? nil : near?.focus { Structure.aim(&k, at: at, p, c) }
                }
                row.append(k)
                ids.append(k.id)
            }
            p.edit(c.id) { c in
                var t = base
                for k in row { var k = k; k.start = t; t += k.duration; c.clips.append(k) }
                Timeline.pack(&c)
            }
            for id in ids {
                for n in motions { if let k = p.comp(c.id)?.clip(id), try Motion.preset(n).kinds.contains(k.kind) { _ = try Motion.apply(n, to: id, c.id, duration: call.pace[Easing.key(n)], new: [id], call, in: &p) } }
            }
            // Transitions where shots are long enough to see them, each as long as it usually is.
            var joins = 0
            for (i, id) in ids.enumerated().dropFirst() {
                let s = shots[min(i, shots.count - 1)], short = min(row[i].duration, row[i - 1].duration)
                guard let d = cut ?? (s.drop ? accent : nil), short >= 0.6 || cut == nil, cut == nil || i % nth == 0 else { continue }
                var t = Transition(type: d.id)
                t.duration = min(t.duration, short * 0.45)
                Edits.change(id, c.id, in: &p) { $0.transitionIn = t }; joins += 1
            }
            for id in ids { if let k = p.comp(c.id)?.clip(id), Structure.hasBars(k, p, c), case let e = p.newID("e") { Edits.change(id, c.id, in: &p) { $0.blurBars(true, e) } } }
            let end = p.comp(c.id).map(Edits.pictureEnd) ?? base
            // A look that lay over all of it still does.
            if replace, let a = main.first?.start, let z = main.last?.end {
                for k in rest where k.kind == .adjustment && k.start < a + e && k.end > z - e && !old.isLocked(k) { Timeline.trim(k.id, atStart: false, to: end, ripple: false, comp: c.id, in: &p) }
            }
            var music: ID?, markers = 0
            if let s = song {
                let m = Edits.media(s, in: &p)
                if s.beats != nil, let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].beats = s.beats; p.media[i].bars = s.bars; p.media[i].bpm = s.bpm }
                // The song may lie there already, from trying it out.
                let there = (p.comp(c.id)?.clips ?? []).filter { $0.kind == .audio && $0.media == m.id && (base == 0 || $0.start >= base - 0.01) }, shut = there.filter(old.isLocked)
                if !shut.isEmpty { throw CommandError("\(Finder.some(shut)) \(shut.count == 1 ? "is" : "are") locked, so this montage can't take \(shut.count == 1 ? "its" : "their") place. Unlock \(shut.count == 1 ? "it" : "them"): \(Finder(project: p, comp: old, open: nil, call: call).unlock(shut)).") }
                p.edit(c.id) { c in c.clips.removeAll { k in there.contains { $0.id == k.id } } }
                var k = Edits.clip(m, id: p.newID("c"), c)
                k.kind = .audio
                k.start = base
                k.sourceIn = from
                k.duration = min(end - base, m.duration > 0 ? m.duration - from : end - base)
                if from > 0.05 { k.props["fadeIn"] = Prop(.number(0.03)) }
                if from + k.duration < m.duration - 0.2 { k.props["fadeOut"] = Prop(.number(min(1.6, k.duration * 0.12).tidy)) }
                // What was set on it stays, but for what belongs to the seconds that played before.
                if let w = old.clips.filter({ x in x.kind == .audio && x.media == m.id && p.comp(c.id)?.clip(x.id) == nil }).max(by: { $0.duration < $1.duration }) {
                    var kept: [String] = []
                    for (n, q) in w.props.sorted(by: { $0.key < $1.key }) where !q.isAnimated && q.value != k.prop(n).value {
                        // (The fades of a montage before this one were made for its length.)
                        if ["fadeIn", "fadeOut"].contains(n), q.value.number < 0.05 || abs(q.value.number - min(1.6, w.duration * 0.12)) < 0.01 { continue }
                        k.props[n] = n.hasPrefix("fade") ? Prop(.number(min(q.value.number, k.duration / 2))) : q
                        kept.append("“\(n)”")
                    }
                    k.effects = w.effects
                    kept += w.effects.map { "“\(EffectRegistry.shared[$0.type]?.name ?? $0.type)”" }
                    if main.isEmpty { call.warn("\(k.label) took the place of \(w.label)\(kept.isEmpty ? "" : " and has its \(Read.list(kept))").") } else if !kept.isEmpty { call.warn("\(k.label) has the \(Read.list(kept)) of \(w.label).") }
                }
                p.edit(c.id) { c in
                    k.lane = Timeline.freeLane(from: -1, k.start, k.end, in: c, down: true)
                    c.clips.append(k)
                }
                music = k.id
                // Two songs at once nobody wants.
                for x in p.comp(c.id)?.clips ?? [] where x.id != k.id && x.kind == .audio && x.enabled && !x.muted && x.duration > long && x.start < k.end - e && x.end > k.start + e && p.item(x.media).map({ tunes.contains($0.path) }) ?? false {
                    let way = old.isLocked(x) ? "" : x.start < k.start - 0.5 ? " To let it end where \(k.id) begins: \(Show.call("trim", ["clip": .string(x.id), "end": .number(k.start.tidy)]))." : " To take it out: \(Show.call("delete_clips", ["clip": .string(x.id)]))."
                    call.warn("\(x.label) plays at the same time as \(k.label), from \(Show.time(max(x.start, k.start))) to \(Show.time(min(x.end, k.end))).\(way)")
                }
                if let b = s.beats, !b.isEmpty { markers = Timeline.markBeats(b, bars: bars, of: m.id, in: &p) }
                // The picture goes out with the music.
                if end - base > 6, let d = EffectRegistry.shared["crossfade"], let last = ids.last { Edits.change(last, c.id, in: &p) { $0.transitionOut = Transition(type: d.id, duration: 1, ease: "linear") } }
            }
            if let grade {
                var k = Clip(id: p.newID("c"), kind: .adjustment, name: grade.name, start: base, duration: end - base)
                p.edit(c.id) { c in k.lane = Edits.top(c); c.clips.append(k) }
                _ = try Effects.add(grade.put.name, grade.put.settings, preset: grade.put.preset, to: k.id, c.id, call, in: &p)
            }
            return ((ids, music, base, markers, joins, p), "Montage\(song.map { " to “\($0.name)”" } ?? "")")
        }

        let c = r.project.mainComp, clips = r.ids.compactMap { c.clip($0) }, end = clips.last?.end ?? 0, files = Set(clips.compactMap(\.media)).count
        let music = song.map { s in " on \(beats.isEmpty ? "even cuts over" : "the beats of") “\(s.name)” (\([r.music, beats.isEmpty ? nil : "\(Int((s.bpm ?? 0).rounded())) bpm"].compactMap { $0 }.joined(separator: ", "))), from \(Show.time(from)) of the song" } ?? " with even cuts; with “music” it follows the beat"
        let again = clips.count > files * 2 ? " Each file is shown about \(Int((Double(clips.count) / Double(files)).rounded())) times; more material makes it livelier." : ""
        let copies = clips.filter(\.blursBars).count, blurred = copies == 0 ? "" : " A blurred copy fills the bars around \(copies == clips.count ? "them" : "\(copies) of them"); to crop them instead: \(Show.call("fit_media", ["project": .string(r.project.id), "style": "crop"]))."
        notes.forEach(call.warn)
        // What is not in it is told, with the length that shows all of it. Where the song or a file is too short for that, shorter shots do.
        let paths = Set(items.map(\.path)), left = paths.subtracting(picks(shots).map { items[$0].path })
        if !left.isEmpty {
            func isAll(_ length: Double, _ every: Int?, whole: Bool = false) -> Bool {
                let s = cuts(length, every).shots
                return Set(picks(s).map { items[$0].path }) == paths && (!whole || (s.last?.length ?? 0) > 0.9 * (s.last?.end ?? 0) / Double(max(1, s.count)))
            }
            // (Second by second at first: a long song has too many of them.)
            let most = (total - (start ?? 0)).rounded(.down), lengths = Array(sequence(first: length.rounded(.up)) { $0 + max(1, (($0 - length) / 10).rounded()) }.prefix { $0 <= most }), fewer: [Int?] = Array(stride(from: (every ?? 9) - 1, to: 0, by: -1))
            var way: [String: JSON]?
            // (Best where the last shot is no leftover.)
            search: for whole in [true, false] {
                for e in [every] + fewer {
                    let pace: [String: JSON] = e.map { e == every ? [:] : ["beats": .num($0)] } ?? [:]
                    if e != every, isAll(length, e, whole: whole) { way = pace; break search }
                    if isAll(most, e), let n = lengths.first(where: { isAll($0, e, whole: whole) }) { way = pace.merging(["duration": .number(n)]) { $1 }; break search }
                }
            }
            let names = r.project.media.filter { left.contains($0.path) }.map(\.label), one = names.count == 1, all = paths.count == 2 ? "both" : "all \(paths.count)"
            let then = way.map { w in r.base == 0 ? " To show \(all): \(call.again(w.merging(["replace": true]) { $1 }))." : call.otherwise("To show \(all)", call.again(w), made: r.ids + [r.music].compactMap { $0 }) } ?? ""
            call.warn("\(names.count > 8 ? "\(names.prefix(7).joined(separator: ", ")) and \(names.count - 7) more" : Read.list(names)) had no room in it, so \(one ? "it isn't" : "they aren't") shown.\(then)")
        }
        // One that was asked for and had room nowhere isn't left out in silence.
        if let cut, r.joins == 0, clips.count > 1 {
            call.warn("No cut has \(cut.name): " + (clips.count > nth ? "shots of \(Show.seconds(clips[0].duration)) are too short for it. More “beats” make them longer." : "there \(clips.count == 2 ? "is only 1 cut" : "are only \(clips.count - 1) cuts")."))
        }
        // Which one was meant by "smooth" or "glitchy" is good to know, and how to have it less often. (On a line of its own, and as something that is still to
        // do: "at every cut. For only every second cut: …" in the first line was read as what had been done, by nine of nine.)
        let joins = clips.count - 1, at = clips.dropFirst().filter { $0.transitionIn != nil }.map { Show.time($0.start) }, name = cut?.name ?? accent?.name ?? "A transition"
        let nths = [2: "second", 3: "third", 4: "fourth"][nth] ?? "\(nth)th"
        var joined = ""
        if r.joins == 0 {} else if cut == nil { joined = "\n\(name) is at \(Read.count(r.joins, "cut")), where the music gets louder (\(at.joined(separator: ", ")))." } else if nth > 1 {
            joined = "\n\(name) is at every \(nths) cut: \(r.joins) of \(joins) (\(at.prefix(12).joined(separator: ", "))\(at.count > 12 ? "…" : ""))."
        } else if r.joins < joins { joined = "\n\(name) is at \(r.joins) of \(joins) cuts; beside the others a shot is too short for it." } else {
            joined = "\n\(name) is at \(joins == 1 ? "the only cut" : "all \(joins) cuts")\(joins > 1 && !call.has("transition_every") && r.base == 0 ? ", because “transition_every” was not given. If only every second cut was to have it, that is still to do: \(Show.call("add_transition", ["project": .string(r.project.id), "clip": "all", "transition": .str(cut?.id), "every": 2]))" : "")."
        }
        if let grade, let k = c.clips.last(where: { $0.kind == .adjustment && $0.name == grade.name && abs($0.start - r.base) < 1e-6 }) { joined += "\n\(k.label) lies over all of it." }
        // How long a shot is, in what was asked for: “2” had been taken for beats where every second cut was meant, and nothing in the answer said so.
        let lens = clips.map(\.duration), short = lens.min() ?? 0, long = lens.max() ?? 0
        func tenths(_ s: Double) -> String { Show.seconds((s * 10).rounded() / 10) }
        let time = long - short < 0.15 ? tenths(lens.reduce(0, +) / Double(max(1, lens.count))) : "\(tenths(short)) to \(tenths(long))"
        var each = " of \(time)"
        if !beats.isEmpty, let bpm = song?.bpm, bpm > 0 {
            let n = lens.map { max(1, Int(($0 * bpm / 60).rounded())) }, a = n.min() ?? 1, b = n.max() ?? 1
            each = " of \(every.map { Read.count($0, "beat") } ?? (a == b ? Read.count(a, "beat") : "\(a) to \(b) beats")) (\(time))"
        }
        let out = clips.last?.transitionOut != nil, fades = r.music.flatMap { c.clip($0) }.map { $0.prop("fadeOut").value.number > 0 } ?? false
        let ends = out ? " In its last second the picture fades out\(fades ? ", and so does the song" : "")." : fades ? " The song fades out at the end." : ""
        let shown = clips.prefix(24).map { k in "\(k.label) \(Show.seconds(k.duration))\(k.kind == .video ? " from \(Show.time(k.sourceIn))" : "")" }.joined(separator: ", ")
        return CommandResult("Made a montage of \(Show.seconds(end - r.base)): \(Read.count(clips.count, "shot"))\(each) from \(Read.count(files, "file"))\(music).\(ends)\(again)\(blurred)\nShots: \(shown)\(clips.count > 24 ? " and \(clips.count - 24) more" : "").\(joined)\nLook at it with contact_sheet. export_video writes the file, if one is wanted.",
                             data: ["clip": .str(r.ids.first), "clips": .list(r.ids), "music": .str(r.music), "duration": .number((end - r.base).tidy), "bpm": .number(((song?.bpm ?? 0) * 10).rounded() / 10), "shots": .num(clips.count), "files": .num(files)])
    }

    /// Movement for a shot: slow zooms on pictures, a little push on calm videos, a hit on the beat where it is loud.
    static func move(_ k: inout Clip, _ s: Shot, turn: Int, _ c: Comp) {
        let spec = ClipProps.scale
        func zoom(_ a: Double, _ b: Double, _ ease: String, over d: Double) {
            var q = Prop(spec.def)
            Edits.animate(&q, spec, [(0, .point(Vec2(a, a)), Easing.named(ease) ?? Easing.all[0]), (d, .point(Vec2(b, b)), Easing.named(ease) ?? Easing.all[0])])
            k.props["scale"] = q
        }
        if k.kind == .image {
            if s.level > 0.74, s.length < 1.4 { zoom(turn % 2 == 0 ? 116 : 110, turn % 2 == 0 ? 104 : 103, "easeOut", over: k.duration); return }
            let far = min(16, 5 + s.length * 3)
            // In and out by turns, drifting a little to alternate sides, never so far that an edge shows. Even speed: a zoom that stops looks
            // like a mistake.
            if turn % 2 == 0 { zoom(103, 103 + far, "linear", over: k.duration) } else { zoom(103 + far, 103, "linear", over: k.duration) }
            let side = Double([-1, 1, 1, -1][turn % 4]) * c.size.x * 0.012
            var q = Prop(ClipProps.position.def)
            Edits.animate(&q, ClipProps.position, [(0, .point(Vec2(-side, 0)), Easing.named("linear") ?? Easing.all[0]), (k.duration, .point(Vec2(side, 0)), Easing.named("linear") ?? Easing.all[0])])
            if k.fit == .fill { k.props["position"] = q }
            return
        }
        if s.level > 0.74, s.drop || s.phrase || turn % 2 == 0 { zoom(s.drop ? 114 : 108, 100, "easeOut", over: min(0.35, k.duration * 0.7)); return }
        if s.level < 0.5, s.length > 1.5 { zoom(100, 105, "linear", over: k.duration) }
    }
}
