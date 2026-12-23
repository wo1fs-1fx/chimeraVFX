import Foundation
import Testing
@testable import VFXAgent
import VFXCore

/// A model sends what an answer names, as it stands. So every call that is offered works, and changes something when that is what it is for. Calls are
/// made up at random here, right ones and wrong ones, and what the answers offer is sent, too.
@Lane4 struct OfferTests {
    /// Two videos with a crossfade, music, a text that moves, a title, effects, a mask and a marker.
    private static let film: Project = {
        let b = try! Bench.trip()
        for c: JSON in [["op": "add_clip", "media": .string(Material.beach.path)], ["op": "add_clip", "media": .string(Material.street.path)], ["op": "add_text", "text": "Hello", "at": 1, "duration": 3],
                        ["op": "add_clip", "media": .string(Material.song.path), "end": "end"], ["op": "add_effect", "clip": "beach", "effect": "vhs"], ["op": "add_transition", "clip": "street", "transition": "crossfade", "duration": 0.5],
                        ["op": "animate", "clip": "Hello", "property": "opacity", "from": 0, "to": 100, "duration": 0.5], ["op": "add_title", "title": "Lower Third", "texts": ["Anna Lee", "Director"], "at": 5, "duration": 3],
                        ["op": "add_mask", "clip": "street", "shape": "ellipse"], ["op": "add_markers", "at": 2, "name": "Here"], ["op": "import_media", "files": .string(Material.sunset.path)]] { b.ok(c) }
        return try! b.project
    }()
    private static let colors: Project = { try! Bench.colors().project }()

    private func bench(_ p: Project) throws -> Bench { let b = Bench(); try b.store.create(p); return b }
    /// All there is, without what is new every time.
    private func state(_ b: Bench) throws -> JSON {
        .array(try b.store.list().map(\.id).sorted().map { id in
            var p = try b.store.load(id)
            (p.created, p.modified, p.counter, p.log) = (.distantPast, .distantPast, 0, [])
            return JSON.from(p)
        })
    }

    /// The calls that stand in a text, in their order, each with the words between it and the one before.
    private func offers(_ text: String) -> [(name: String, args: JSON, words: Substring)] {
        var out: [(name: String, args: JSON, words: Substring)] = [], rest = text[...]
        while let m = rest.range(of: #"\b[a-z]+(_[a-z]+)* \{"#, options: .regularExpression) {
            let name = String(rest[m].dropLast(2)), open = text.index(before: m.upperBound)
            var depth = 0, quoted = false, escaped = false, end = open
            for i in text[open...].indices {
                let c = text[i]
                end = i
                if escaped { escaped = false } else if c == "\\" { escaped = quoted } else if c == "\"" { quoted.toggle() } else if !quoted, c == "{" { depth += 1 } else if !quoted, c == "}" { depth -= 1; if depth == 0 { break } }
            }
            if let a = try? JSON.parse(String(text[open...end])), a.object != nil, Op.find(name) != nil { out.append((name, a, rest[..<m.lowerBound])) }
            rest = text[text.index(after: end)...]
        }
        return out
    }

    // MARK: Made up at random

    private struct Dice {
        var s: UInt64
        mutating func roll(_ n: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(max(1, n))) }
        mutating func one<T>(_ l: [T]) -> T { l[roll(l.count)] }
        mutating func percent(_ p: Int) -> Bool { roll(100) < p }
    }

    private static let words: [String: [JSON]] = [
        "effect": ["vhs", "glow", "blur", "e1", "e8", "Glow", "fade", "zoom in", "louder", "reverb", "all", "crossfade", "glwo", "cinema bars", "volume"], "effects": ["vhs", "glow", "all"],
        "transition": ["crossfade", "wipe", "fade to black", "glitch", "slide", "zoom", "none", "fade"], "motion": ["zoom in", "fade", "fade out", "pop", "slow push in", "slide in from the left", "bounce", "none", "shake", "zoom in, fade"],
        "look": ["Honey Hour", "warm", "cinematic", "black and white", "none", "vintage"], "style": ["warm", "a bit warmer", "cinematic", "black and white", "hero", "darker", "vintage film", "blue"], "title": ["Lower Third", "Clean Title", "Sale", "Hello", "chrome"],
        "text": ["Hello", "Sale", "", "50", "Anna Lee"], "property": ["scale", "opacity", "position", "rotation", "volume", "text", "x", "glow.amount", "vhs.wear", "speed", "size", "color", "all"],
        "color": ["red", "#FF8800", "warm", "transparent", "blue to pink"], "generator": ["clouds", "snow", "gradient", "stars", "audio bars"], "shape": ["circle", "star", "rectangle", "heart"], "ease": ["easyEase", "bounce", "linear", "smooth"],
        "project": ["trip"], "name": ["Intro", "Hello"], "preset": ["Default", "Strong", "Creepy Fog"], "expression": ["wiggle(2, 20)", "time * 10", "loopOut()"], "mask": ["m1", "all", "ellipse"], "position": ["center", "top left", "100, 50", "50%, 20%"]]

    private func value(_ a: Arg, _ d: inout Dice) -> JSON {
        // Now and then something that belongs elsewhere.
        if d.percent(6) { return d.one(["50%", 0, "all", "end", -1, true, "c2", "", 1000, "fade"]) }
        if let w = Self.words[a.name] { return d.one(w) }
        switch a.kind {
        case .clip, .clips: return d.one(["c1", "c2", "c3", "c4", "c6", "c7", "c8", "all", "c2, c4", "texts", "videos", "Hello", "lane 1", "lane 0", "music", "beach", "c99", "Anna Lee"])
        case .number: return d.one([0, 1, 2, -1, 0.5, 50, 100, 150, 30, "50%", "-6 dB", 12])
        case .integer: return d.one([0, 1, 2, -1, 3, 10])
        case .time: return d.one([0, 1, 2.5, "end", "end-1", "0:03", 4, 12, "50%", 0.5, 7, "beat 4"])
        case .flag: return d.one([true, false, "yes"])
        case .value: return d.one([0, 50, 100, 120, "200", "red", "center", "100, 50", "50%", -20, 1.5])
        case .choice(let c): return d.percent(85) ? .string(d.one(c)) : "wrong"
        case .media: return d.one(["m1", "beach", "street", "m9", "song", "sunset"])
        case .file, .files: return .string(d.one([Material.sunset, Material.beach, Material.tower]).path)
        case .lines: return d.one([["Hello"], ["Anna Lee", "Host"], ["1", "2", "3"], "Hello"])
        case .list: return d.one([[["time": 0, "value": 0], ["time": 1, "value": 100]], [["time": 0, "speed": 1], ["time": 1, "speed": 2]]])
        case .object: return d.one([["amount": 50], ["opacity": 50], ["volume": 30], ["scale": 120, "rotation": 5], ["strength": "strong"], ["color": "red"], ["position": "top left"], ["speed": 2], ["fadeOut": 1], ["x": 100]])
        case .text: return d.one(["Hello", "vhs", "fade", "50", "all", "warm"])
        }
    }

    /// What would take long, ask the person or write files, and what is about other things than the video.
    private static let quiet: Set<String> = ["add_captions", "track", "remove_silence", "cut_to_beat", "delete_project", "duplicate_project", "undo", "redo", "save", "relink_media", "import_media", "replace_media", "match_loudness", "fit_cuts_to_beats", "copy_effects"]

    /// Sends a call and then, each on a project as it was after it, all that the answer offers. Returns how many that were.
    /// - Parameter seen: What was tried already, by command.
    /// - Parameter rest: What none of them is about.
    @discardableResult private func follow(_ op: String, _ args: [String: JSON], on p: Project, mark: String = "", _ seen: inout Set<String>, rest: (Project) -> [Clip] = { _ in [] }) throws -> Int {
        let b = try bench(p), sent = "\(op) \(JSON.object(args).string())", r = Talk(b, tools: .all).call(op, .object(args))
        var before: [(String, JSON)] = [], tried = 0
        for o in offers(r.text) {
            // (“undo, then …” and “clear_animation {…}, then …” are two steps.)
            let back = o.words.range(of: "undo, then", options: .backwards).map { !o.words[$0.upperBound...].contains(".") } ?? false
            let steps = (back ? [("undo", [:] as JSON)] : []) + (o.words == ", then " ? before : []) + [(o.name, o.args)]
            before = steps
            // What only stands for something, and files that would be written.
            guard !o.args.string().contains("<"), !["export_video", "render_frame"].contains(o.name), seen.insert("\(op) \(steps.map { "\($0.0) \($0.1.string())" })").inserted else { continue }
            let c = try bench(p), t = Talk(c, tools: .all)
            _ = t.call(op, .object(args))
            let was = try state(c)
            tried += 1
            // Who made two mistakes hears of the second one after the first.
            let same = o.args.object?.filter { args[$0.key] == $0.value && $0.key != "clip" }.keys.map { $0 } ?? []
            var second = false
            for s in steps {
                let q = t.call(s.0, s.1)
                if q.bad, s.0 == o.name, same.contains(where: { q.text.contains("“\($0)”") || q.text.contains(".\($0)”") }) { second = true; break }
                #expect(!q.bad, "REFUSED \(mark) \(sent) offers \(s.0) \(s.1.string()) → \(q.text)\n   in: \(r.text)")
            }
            #expect(try rest(c.project) == rest(p), "ELSEWHERE \(mark) \(sent) offers \(steps.map { "\($0.0) \($0.1.string())" }.joined(separator: ", then ")), and that is about something else.\n   in: \(r.text)")
            // (An effect can stand already where such a call puts it.)
            guard !second, Op.find(o.name)?.use == .changes, o.name != "reorder_effects" else { continue }
            #expect(try state(c) != was, "NOTHING \(mark) \(sent) offers \(o.name) \(o.args.string()), and that changes nothing.\n   in: \(r.text)")
        }
        return tried
    }

    @Test func whatIsOfferedWorks() throws {
        let fuzz = Int(ProcessInfo.processInfo.environment["RV_FUZZ"] ?? "") ?? 1, first = UInt64(ProcessInfo.processInfo.environment["RV_SEED"] ?? "") ?? 1
        let ops = Op.all.filter { $0.use == .changes && !Self.quiet.contains($0.name) }
        var tried = 0, seen: Set<String> = []
        for n in 0..<(250 * fuzz) {
            var d = Dice(s: (first &+ UInt64(n)) &* 0x9E3779B97F4A7C15)
            for _ in 0..<3 { _ = d.roll(2) }
            let p = d.percent(75) ? Self.film : Self.colors, op = d.one(ops)
            var args: [String: JSON] = ["project": "trip"]
            for a in op.args where a.name != "comp" && d.percent(a.required || a.name == "clip" ? 90 : 25) { args[a.name] = value(a, &d) }
            tried += try follow(op.name, args, on: p, mark: "(\(first &+ UInt64(n)))", &seen)
        }
        #expect(tried > 12 * fuzz, "Only \(tried) calls were offered")
    }

    /// What a style can't do is told with a call, and that is one for these clips.
    @Test func whatAStyleOffersWorks() throws {
        let b = try bench(Self.film)
        b.ok(["op": "style", "clip": "c2", "style": "snow, warm, slow push in"]); b.ok(["op": "set", "clip": "snow", "set": ["locked": true]])
        let p = try b.project
        var tried = 0, seen: Set<String> = []
        for words in ["no snow, less snow", "heavy snow", "no look", "no effects", "glow, no other effects", "no transitions, no zoom", "stop the movement", "no music", "no sound effects", "freeze the last frame", "speed ramp", "reverb", "iris", "aurora", "clouds", "clear voice", "fade", "fade to black", "crossfade", "noir", "vintage, noir", "darker, less warm", "brightness", "hue, gamma", "coarse burlap", "black background", "4:3, 24 fps", "vertical, 4:5", "chipmunk, bass", "bigger", "top left", "large", "red text", "fancy font", "monospace", "more letter spacing", "lower third", "muted", "color", "color match", "color grading", "fast cuts", "cut it in half", "crop the top", "crop to square", "louder", "slower", "5600K", "transition", "subtle"] {
            for c in ["c2", "c2, c4", "all", "texts", "music"] { tried += try follow("style", ["project": "trip", "clip": .string(c), "style": .string(words)], on: p, &seen) }
        }
        #expect(tried > 40, "Only \(tried) calls were offered")
    }

    /// Words for a whole clip with a stretch of time beside them: what is offered for that part only does it, whatever kind of clip it is.
    @Test func offersForAPart() throws {
        var tried = 0, seen: Set<String> = []
        for clip in ["beach", "street", "Hello", "song", "Anna Lee", "beach, song", "all", "texts", "lane 0"] as [JSON] {
            for (op, more) in [("mute", [:]), ("hide", [:]), ("set_volume", ["volume": 20]), ("slow_motion", [:]), ("fade_audio", [:]), ("fade_out_audio", [:]), ("rotate", ["degrees": 10]), ("remove_audio", [:]), ("delete_clips", [:])] as [(String, [String: JSON])] {
                for (a, z) in [(1, 2.5), (2, 7), (5.5, 7)] as [(Double, Double)] { tried += try follow(op, more.merging(["project": "trip", "clip": clip, "start": .number(a), "end": .number(z)]) { $1 }, on: Self.film, &seen) }
            }
        }
        for op in ["mute", "hide_text", "remove_text", "remove_music", "remove_sound", "remove_overlay", "mute_music", "fade_music", "slow_motion"] { tried += try follow(op, ["project": "trip", "from": 1.5, "to": 6], on: Self.film, &seen) }
        #expect(tried > 150, "Only \(tried) calls were offered")
    }

    /// What is offered for something in a group is about that group. Without its place the call would cut the video in its stead.
    @Test func offersInAGroup() throws {
        let b = try Bench.trip(), row = b.ok(["op": "add_clip", "media": .list([Material.beach, Material.street, Material.talk].map(\.path))]).clips, two = JSON.string("\(row[1]), \(row[2])"), film = JSON.string(row[2])
        let text = b.ok(["op": "add_text", "text": "Hello", "at": 1, "duration": 6]).clip, song = b.ok(["op": "add_clip", "media": .string(Material.song.path), "end": "end"]).clip
        for (name, clip) in [("One", two), ("Words", .string(text)), ("Music", .string(song))] as [(JSON, JSON)] { b.ok(["op": "group", "clip": clip, "name": name]) }
        let sound = b.ok(["op": "detach_audio", "clip": film]).clip, p = try b.project
        // (The clip of the group may be offered to be as long as the group.)
        func rest(_ p: Project) -> [Clip] { p.mainComp.clips.filter { $0.kind != .comp } }
        let calls: [(op: String, args: [String: JSON])] = [
            ("cut", ["comp": "One", "to": 4]), ("cut", ["comp": "One", "from": 4]), ("extract", ["comp": "One", "from": 1, "to": 5]), ("extract", ["clip": two, "from": 1, "to": 5]), ("trim", ["comp": "One", "start": 1, "end": 5]), ("trim", ["comp": "One", "duration": 2]),
            ("trim", ["clip": two, "start": 1, "end": 5]), ("trim", ["clip": two, "end": 2]), ("trim", ["clip": film, "start": 5, "end": 8]), ("trim", ["clip": .string(text), "start": 1, "end": 3]), ("trim", ["clip": .string(song), "start": 1, "end": 3]),
            ("delete_clips", ["clip": two, "from": 1, "to": 5]), ("delete_clips", ["clip": film, "from": 5, "to": 8]), ("remove_text", ["comp": "Words", "from": 1, "to": 3]), ("delete_song", ["clip": .string(song), "from": 1, "to": 3]),
            ("delete_range", ["comp": "One", "from": 5, "to": 1]), ("delete_range", ["comp": "One", "from": "end-2", "to": 4]), ("delete_range", ["comp": "One", "from": "end", "to": 2]), ("delete_range", ["clip": .string(row[1]), "from": 5, "to": 8]),
            ("delete_range", ["comp": "One", "from": 5, "to": 8, "keep": .string(sound)])]
        for c in calls { var seen: Set<String> = []; #expect(try follow(c.op, c.args.merging(["project": "trip"]) { a, _ in a }, on: p, &seen, rest: rest) > 0, "\(c.op) \(JSON.object(c.args).string())") }
        // A sound is cut on its lane, as it is outside of a group.
        #expect(b.no(["op": "delete_clips", "clip": .string(song), "from": 1, "to": 3]).message.contains(#"To take only 0:01.00–0:03.00 out of it: split {"at": "1, 3", "clip": "\#(song)"}, then delete_clips with that part."#))
        // Around what is locked in there.
        b.ok(["op": "set", "clip": .string(sound), "set": ["locked": true]])
        var seen: Set<String> = []
        #expect(try follow("delete_range", ["project": "trip", "comp": "One", "from": 1, "to": 5], on: b.project, &seen, rest: rest) > 0)
        // How a call was read is said of the group, too.
        b.ok(["op": "set", "clip": .string(sound), "set": ["locked": false]])
        for (call, says) in [(["op": "trim", "comp": "One", "end": 6], "so this is about all of “One”."), (["op": "trim", "comp": "One", "clip": "all", "end": 5], "read as the end of “One”."), (["op": "delete_range", "comp": "One", "from": "end-1"], "read as the end of “One”.")] as [(JSON, String)] {
            let r = b.ok(call)
            #expect(r.all.contains(says), "\(r.all)")
        }
    }

    /// Mistakes whose answers offered what couldn't work: times in the wrong order or outside of the video, all of it, a title too short for its words.
    @Test func offersAfterMistakes() throws {
        let film: [(op: String, args: [String: JSON], offers: Int)] = [
            ("trim", ["clip": "c2, c4", "start": 5, "end": 2], 3), ("trim", ["clip": "c2, c4", "start": 0, "end": 4], 2), ("trim", ["clip": "all", "in": 3, "out": 500], 2),
            ("trim", ["clip": "c2, c4", "start": 0, "end": 500], 0), ("trim", ["clip": "c2, c4", "start": "all", "end": 2], 0), ("trim", ["clip": "c99", "end": 6], 0), ("trim", ["clip": "c99", "end": 4], 1),
            ("delete_range", ["from": "end-1", "to": 0], 1), ("delete_range", ["from": "end-1", "to": 3], 2), ("speed_ramp", ["points": [["time": 1, "speed": 1], ["time": 2, "speed": 1]]], 0),
            ("speed_ramp", ["points": [["time": 1, "speed": 2], ["time": 2, "speed": 2]]], 1), ("analyze_media", ["media": "song"], 1)]
        for c in film { var seen: Set<String> = []; #expect(try follow(c.op, c.args.merging(["project": "trip"]) { a, _ in a }, on: Self.film, &seen) == c.offers, "\(c.op) \(JSON.object(c.args).string())") }
        // Three words, one after the other, and the pictures end before the last one.
        let b = try Bench.trip()
        b.ok(["op": "add_clip", "media": .string(Material.beach.path), "duration": 4])
        b.ok(["op": "add_title", "title": "Word Slam", "texts": ["One Two Three Four Five"], "at": 0, "duration": 4])
        let p = try b.project
        var seen: Set<String> = []
        for d in [1, 2, 3] as [Double] { #expect(try follow("trim", ["project": "trip", "clip": "c2", "duration": .number(d)], on: p, &seen) >= 0) }
    }
}
