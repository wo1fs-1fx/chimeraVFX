import CoreGraphics
import Foundation
import Metal
import simd
import VFXCore
import VFXEffects
import VFXRender

extension Op {
    static let trackOps: [Op] = [
        Op("track", .motion, .changes, "Makes titles, stickers or an effect follow a face, a person or a thing in a video", [
            Arg("clip", .clip, "The video; without it the one that lies there at that moment", aliases: ["id", "video", "clip_id", "in", "footage"]),
            Arg("box", .value, "What to follow, tight around it: left, top, right, bottom in percent of the frame, as render_frame shows it, like \"40, 25, 52, 48\"", aliases: ["region", "rect", "bbox", "bounding_box", "area", "rectangle", "roi"]),
            Arg("point", .value, "Or only its middle: \"46%, 36%\"", aliases: ["position", "center", "spot", "xy", "location"]),
            Arg("follow", .choice(["face", "person"]), "Finds it by itself, without a box: the largest face, or the main person, animal or thing", aliases: ["what", "subject", "find", "object", "target"]),
            Arg("at", .time, "The moment of the timeline at which the box is right: the one of the render_frame it was measured in", aliases: ["time", "moment", "t"]),
            Arg("attach", .clips, "The clips that go with it from now on: they hang on an invisible clip that follows it. They keep the place beside it that they have at that moment", aliases: ["clips", "attached", "followers", "children", "stick", "with", "title", "sticker", "attach_to"]),
            Arg("place", .choice(["on", "above", "below", "left", "right"]), "Puts them on it or beside it; they stay where they are without it", aliases: ["side", "where"]),
            Arg("effect", .text, "An effect or mask of the video whose center goes with it: \"censor\", \"mask\"", aliases: ["effects", "mask", "property"]),
            Arg("scale", .flag, "They also get larger and smaller with it", aliases: ["grow", "resize"]), Arg("rotation", .flag, "They also turn with it", aliases: ["rotate", "turn"]),
            Arg("from", .time, "Only from here on; the clip's start, or that of what is attached, without it. An effect keeps what it did before"), Arg("to", .time, "Only up to here"),
            Arg("null", .clip, "The invisible clip of an earlier track: goes on with it from “at”, where it was lost", aliases: ["continue", "resume", "go_on"]), .comp,
        ], aliases: ["follow", "track_motion", "motion_track", "motion_tracking", "motion_tracker", "tracker", "track_object", "follow_object", "object_tracking", "track_face", "follow_face", "track_person", "stick_to", "attach_to_object"],
           order: ["clip", "box"], example: ["clip": "c1", "box": "40, 25, 52, 48", "at": 2, "attach": "c5"], reading: { given, _ in
            // "follow": "the dog": what it can't look for by a word, it can't guess.
            if let w = given["follow"]?.text, !["face", "person"].contains(Easing.key(w)) {
                if let s = Track.subject(w) { given["follow"] = .string(s) }
                else if given["box"] == nil, given["point"] == nil { throw CommandError("“follow” finds a \"face\" or the main \"person\". For \(Read.quoted(given["follow"] ?? "")) look at a render_frame and say where it is: “box” with left, top, right, bottom in percent.") }
                else { given["follow"] = nil }
            }
        }, run: Track.run),
    ]
}

/// Things that stick to what moves in a video.
enum Track {
    private static let faces: Set<String> = ["face", "head", "mouth", "eye", "nose", "lip"]
    private static let bodies: Set<String> = ["person", "subject", "man", "woman", "body", "speaker", "human", "people", "main", "dancer", "animal", "somebody", "someone", "guy", "lady", "girl", "boy", "kid", "child", "children", "baby", "skater",
                                              "skateboarder", "snowboarder", "surfer", "skier", "runner", "walker", "jogger", "swimmer", "cyclist", "biker", "rider", "driver", "player", "athlete", "singer", "actor", "actress", "host", "performer", "dog", "puppy", "cat", "horse", "bird"]

    /// What it finds by itself of what somebody wants to follow.
    static func subject(_ said: String) -> String? {
        let w = Set(Op.words(said).flatMap { [$0, $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0] })
        return w.isDisjoint(with: faces) ? w.isDisjoint(with: bodies) ? nil : "person" : "face"
    }

    /// "follow the skater", "motion tracking", "stick to her face". (Bad tracking is something a tape has, and close tracking letters.)
    static func isMeant(_ said: String) -> Bool {
        let w = Set(Op.words(said))
        if !w.isDisjoint(with: ["follow", "follows", "following", "track", "tracks", "tracked", "tracker"]) { return w.isDisjoint(with: ["path", "button", "audio", "sound", "music"]) }
        if w.contains("tracking") { return subject(said) != nil || !w.isDisjoint(with: ["motion", "object", "point", "planar", "video", "auto"]) }
        return w.contains("to") && !w.isDisjoint(with: ["stick", "sticks", "attach", "attached", "pin", "pinned", "glue", "glued"]) && subject(said) != nil
    }

    /// The same wish as a call of this command: what was named goes along, or is the video to look at.
    static func meant(by arg: String, _ said: String, _ call: Call) throws -> Detour? {
        guard isMeant(said) else { return nil }
        let all = try call.finder(call.project()).editable(), more = all.filter { $0.kind != .video && $0.spec("position") != nil }
        var args: [String: JSON] = ["clip": all.first { $0.kind == .video }.map { .string($0.id) } ?? .null]
        if !more.isEmpty { args["attach"] = .list(more.map(\.id)) }
        if let s = subject(said) { args["follow"] = .string(s) }
        return call.handed(to: "track", without: arg, args, "“\(said)” is what the command track does, so that was used.")
    }

    /// The call that does it, for those who have something else to finish first.
    static func tip(_ said: String, _ id: ID) -> String {
        "“\(said)” isn't done yet. That is a command of its own: \(Show.call("track", ["attach": .string(id), "follow": .string(subject(said) ?? "person")]))."
    }

    /// "follow": "the skater" among the things to set, when no clip is called that.
    static func taken(from list: inout [(name: String, value: JSON)], _ f: Finder) -> String? {
        guard let i = list.firstIndex(where: { ["follow", "follows", "track", "stickto", "attachto"].contains(Easing.key($0.name)) }), let s = list[i].value.text, subject(s) != nil, (try? f.clip(list[i].value)) == nil else { return nil }
        list.remove(at: i)
        return "follow \(s)"
    }

    static func run(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p), named = try call.has("clip") ? f.clip() : nil
        let hung = try call.has("attach") ? f.editable("attach") : []
        let old = try call.has("null") ? f.editable(one: "null") : nil, c = f.comp
        if let old, old.kind != .null { throw CommandError("\(old.label) is \(old.article): “null” is the invisible clip that an earlier track made.") }
        let given = try f.moment("at"), k = try clip(named, given, old, under: hung, call, f)
        if let given, !k.contains(given) { throw CommandError("\(k.label) is on screen from \(Show.time(k.start)) to \(Show.time(k.end)), not at \(Show.time(given)).") }
        if hung.contains(where: { $0.id == k.id }) { throw CommandError("\(k.label) is the video itself. “attach” names the clips that go with what moves in it.") }
        if let odd = hung.first(where: { $0.spec("position") == nil }) { throw CommandError("\(odd.label) is \(odd.article) and has no place of its own, so it can't go along.\(odd.kind == .adjustment ? " Put its effect on the video and name it in “effect”." : "")") }
        var spots: [Slot] = []
        do { spots = try call.text("effect").map { try places(of: $0, k, f) } ?? [] } catch let e as CommandError where !hung.isEmpty {
            // What is attached goes along all the same.
            call.warn("“effect” was left out: \(e.message)")
        }
        // (To be followed a video may be locked, but not to be changed.)
        if !spots.isEmpty { _ = try f.unlocked([k]) }

        // What, where and when.
        call.progress(0.02, "Looking at \(k.name)")
        let e = Evaluator(project: p, comp: c), wanted = try call.text("follow"), box = ["box", "point"].first(where: call.has), isShown = box != nil && (given != nil || wanted == nil), what = isShown ? "spot" : wanted ?? "spot", mark: Tracking.Mark
        if let wanted, !isShown {
            if let box { call.warn("“\(box)” was left out: without “at” nobody knows to which moment it belongs. “follow” finds the \(wanted) by itself.") }
            mark = try look(for: wanted, k, given, near: hung, e, call)
        } else {
            let m = try self.mark(call, f, at: given ?? k.start)
            guard given != nil || k.duration < c.frame * 1.5 else { throw CommandError("“at” is missing: at which moment is it there? It is the “time” of the render_frame in which you saw it.") }
            mark = m
        }
        // A title for three seconds needs to know no more than these.
        let start = min(hung.map(\.start).min() ?? k.start, mark.at), end = max(hung.map(\.end).max() ?? k.end, mark.at + c.frame)
        let from = old != nil ? mark.at : try f.moment("from") ?? start, to = try f.moment("to") ?? (old != nil ? k.end : end)
        guard from <= mark.at + 1e-6, to > mark.at else { throw CommandError("“at” has to lie between “from” and “to”: it is \(Show.time(mark.at)).") }
        let news = call.progress, stops = call.engine.stops
        let found = try Tracking.follow(mark, clip: k.id, in: p, comp: c.id, from: from, to: to, progress: { news(0.05 + 0.9 * $0, "Following it in \(k.name)") }, stop: stops)
        guard let first = found.places.first?.t, let last = found.places.last?.t, last > first || found.lostAfter == nil && !found.wasStopped else {
            throw CommandError(found.wasStopped ? "It was stopped before anything was followed." : "It couldn't be followed at all: in the pictures next to \(Show.time(mark.at)) it isn't found again. Put the box tightly around something with clear edges, or choose another moment.")
        }

        let size = try call.flag("scale") ?? (old?.props["scale"]?.isAnimated ?? false), turn = try call.flag("rotation") ?? (old?.props["rotation"]?.isAnimated ?? false), side = try call.text("place")
        let needsNull = spots.isEmpty || !hung.isEmpty || old != nil
        let (null, keys): (Clip?, Int) = try call.edit { p in
            guard var c = p.comp(c.id), let now = c.clip(k.id) else { throw CommandError("\(k.label) isn't there any more.") }
            guard now.start == k.start, now.sourceIn == k.sourceIn, now.speed == k.speed, now.reversed == k.reversed, now.fit == k.fit, now.parent == k.parent, now.props == k.props else { throw CommandError("\(k.label) was changed while it was followed, so nothing fits any more. Follow it again.") }
            var null = old.flatMap { c.clip($0.id) }, keys = 0
            if needsNull {
                if null == nil {
                    let a = max(k.start, from), n = Clip(id: p.newID("c"), kind: .null, name: c.freeName("\(what.capitalized) in \((k.name as NSString).deletingPathExtension)"), lane: max(1, (([k] + hung).map(\.lane).max() ?? 0) + 1), start: a, duration: min(k.end, to) - a)
                    null = Timeline.place(n, .free, in: &c)
                }
                guard var n = null, let i = c.index(n.id) else { throw CommandError("The invisible clip isn't there any more.") }
                found.write(on: &n, c, size: size, turn: turn)
                n.notes = n.notes ?? Clip.track(in: k)
                c.clips[i] = n
                null = n
                keys = n.prop("position").keys.count
                let e = Evaluator(project: p, comp: c)
                let hanging = roots(hung, c).filter { $0 != n.id }
                for id in hanging { if let i = c.index(id) { c.clips[i].hang(on: n.id, e, at: mark.at) { Geometry.world(n, e, time: $0) } } }
                if let side { put(hanging, side, of: mark, on: n, hair: what == "face" ? 0.55 : 0, &c, p) }
            }
            for s in spots { if let i = c.index(k.id) { keys = max(keys, write(found, s, on: &c.clips[i], c, p, goesOn: call.has("from"))) } }
            _ = p.edit(c.id) { $0 = c }
            return ((null, keys), "Follow \(what == "spot" ? "something in “\(k.name)”" : "the \(what) in “\(k.name)”")")
        }
        return answer(found, k, mark, null, hung, spots.map(\.name), keys, what, asked: from...to, isGoingOn: old != nil, c, call)
    }

    private static func answer(_ found: Tracking.Found, _ k: Clip, _ mark: Tracking.Mark, _ null: Clip?, _ hung: [Clip], _ spots: [String], _ keys: Int, _ what: String, asked: ClosedRange<Double>, isGoingOn: Bool, _ c: Comp, _ call: Call) -> CommandResult {
        let first = found.places.first?.t ?? mark.at, last = (found.places.last?.t ?? mark.at) + c.frame, thing = what == "spot" ? "it" : "the \(what)"
        let all = found.lostAfter == nil && found.lostBefore == nil && !found.wasStopped
        var s = ""
        if let null { s = "\(null.label) \(isGoingOn ? "goes on with" : "goes along with") \(thing) from \(Show.time(first)) to \(Show.time(last))\(all ? "" : " only"), with \(Read.count(keys, "keyframe"))." }
        if !hung.isEmpty { s += " \(Finder.some(hung)) \(hung.count == 1 ? "hangs" : "hang") on it." }
        if !spots.isEmpty { s += "\(s.isEmpty ? "" : " ")\(Read.list(spots)) of \(k.id) \(spots.count == 1 ? "goes" : "go") along with \(thing) from \(Show.time(first)) to \(Show.time(last))." }
        if found.wasStopped { s += " Then it was stopped." }
        let why = ["left": "it leaves the picture", "cut": "another shot begins", "hidden": "it is covered or looks quite different"][found.why.rawValue] ?? ""
        if let t = found.lostAfter, !found.wasStopped {
            s += " It was lost after \(Show.time(t)): \(why)."
            let on: [String: JSON]? = null.map { ["null": .string($0.id)] } ?? spots.first.map { ["effect": .string($0), "from": .number(min(k.end - c.frame, t + 1).tidyTime)] }
            if let on, found.why != .cut { s += " Where it can be seen again, go on with \(Show.call("track", .object(on.merging(["clip": .string(k.id), "at": .number(min(k.end - c.frame, t + 1).tidyTime), "box": "…"]) { $1 })))." }
        }
        if let t = found.lostBefore, !found.wasStopped { s += " Before \(Show.time(t)) it isn't there\(found.lostAfter == nil ? ": \(why)" : "")." }
        for r in found.covered.prefix(3) { call.warn("From \(Show.time(r.lowerBound)) to \(Show.time(r.upperBound)) something is in front of it. There it goes on as it must have gone.") }
        if let null, hung.isEmpty { s += " Hang clips on it with \(Show.call("set", ["clip": "…", "set": ["parent": .string(null.id), "position": "0, 0"]])): their position counts from it then." }
        // Whoever sees only single pictures can tell from these whether it was the right thing.
        func near(_ share: Double) -> Tracking.Place? { let t = first + (last - first) * share; return found.places.min { abs($0.t - t) < abs($1.t - t) } }
        func percent(_ x: Double, of all: Double) -> Int { Int((x / all * 100 + 50).rounded()) }
        let some = [0.1, 0.5, 0.9].compactMap(near), times = some.map { (($0.t * 100).rounded() / 100).short }
        let there = some.map { "(\(percent($0.position.x, of: c.size.x)), \(percent($0.position.y, of: c.size.y)))" }
        if found.places.count > 2 { s += " Look at render_frame with “at” \"\(times.joined(separator: ", "))\": its middle should be at \(Read.list(there)) percent of the frame there." }
        let far = found.places.map { ($0.position - mark.middle).length }.max() ?? 0
        if last - first > 0.5, far < c.size.x * 0.004 { call.warn("It hardly moves, by \(Read.count(Int(far.rounded(.up)), "pixel")) at most. If it does in the video, the box was beside it.") }
        // (Over a head there isn't always room.)
        for k in hung { if let (t, long) = outside(k, first, last, c, call) { call.warn("\(k.label) is outside the frame for about \(Show.seconds(long)), at \(Show.time(t)) for example. Bring it nearer with set: its position counts from what it goes along with.") } }
        func time(_ t: Double?) -> JSON { t.map { .number($0.tidyTime) } ?? .null }
        return CommandResult(s, data: ["null": null.map { .string($0.id) } ?? .null, "clip": .string(k.id), "from": time(first), "to": time(last), "at": time(mark.at), "box": spot(mark, c), "lost_after": time(found.lostAfter), "lost_before": time(found.lostBefore),
                                       "why": all ? .null : .string(found.wasStopped ? "stopped" : found.why.rawValue), "keyframes": .number(Double(keys)), "attached": .list(hung.map(\.id)),
                                       "last_place": found.places.last.map { ["x": .number(($0.position.x / c.size.x * 100 + 50).tidy), "y": .number(($0.position.y / c.size.y * 100 + 50).tidy)] } ?? .null])
    }
    /// Whether something that goes along can hardly be seen now and then: a moment in the middle of that, and for how long it is so.
    private static func outside(_ k: Clip, _ first: Double, _ last: Double, _ c: Comp, _ call: Call) -> (at: Double, long: Double)? {
        guard let p = try? call.project(), let c = p.comp(c.id), let k = c.clip(k.id) else { return nil }
        let a = max(k.start, first), b = min(k.end, last), step = max(c.frame, (b - a) / 30)
        /// How much of a stretch lies within the frame.
        func seen(_ from: Double, _ to: Double, _ size: Double) -> Double { max(0, min(to, size / 2) - max(from, -size / 2)) / max(1, to - from) }
        func isOut(_ t: Double) -> Bool {
            guard let x = Sizing.box(k, p, c, at: t) else { return false }
            return seen(x.min.x, x.max.x, c.size.x) * seen(x.min.y, x.max.y, c.size.y) < 0.5
        }
        let out = Array(stride(from: a, to: b, by: step)).filter(isOut)
        return out.isEmpty ? nil : (out[out.count / 2], Double(out.count) * step)
    }
    private static func spot(_ m: Tracking.Mark, _ c: Comp) -> JSON {
        let a = m.middle - m.size * 0.5, b = m.middle + m.size * 0.5
        return .string([a.x / c.size.x, a.y / c.size.y, b.x / c.size.x, b.y / c.size.y].map { (($0 * 1000 + 500).rounded() / 10).short }.joined(separator: ", "))
    }

    // MARK: What is meant

    private static func clip(_ named: Clip?, _ at: Double?, _ old: Clip?, under hung: [Clip], _ call: Call, _ f: Finder) throws -> Clip {
        if let named {
            if named.kind == .comp {
                let inner = f.project.comp(named.comp)?.clips.filter { $0.kind == .video } ?? []
                throw CommandError("\(named.label) is a nested composition. \(inner.isEmpty ? "There is no video in it." : "Name the video in it: \(Finder.some(inner)).") What goes along has to be in there, too.")
            }
            // The title was named, and it is what is to go along.
            if named.kind != .video { throw CommandError("\(named.label) is \(named.article). “clip” is the video in which something moves; what goes along with it is named in “attach”.") }
            return named
        }
        let c = f.comp, videos = c.clips.filter { $0.kind == .video && $0.enabled && !c.lane($0.lane).hidden }.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }, t = at ?? old?.start
        guard let any = videos.first else { throw CommandError("There is no video on the timeline yet, only what moves in one can be followed.") }
        guard let t else {
            // What goes along lies over it, most of the time.
            func shared(_ v: Clip) -> Double { hung.map { min($0.end, v.end) - max($0.start, v.start) }.max() ?? 0 }
            return videos.max { shared($0) < shared($1) } ?? any
        }
        let there = videos.filter { $0.contains(t) }
        guard let one = there.first else { throw CommandError("There is no video at \(Show.time(t)). \(any.label) goes from \(Show.time(any.start)) to \(Show.time(any.end)).") }
        guard there.count > 1, call.has("box") || call.has("point"), let m = try? mark(call, f, at: t) else { return one }
        return Stage.hits(m.middle, Evaluator(project: f.project, comp: c), time: t).compactMap { c.clip($0) }.first { $0.kind == .video } ?? one
    }

    /// The box around what is to be followed.
    private static func mark(_ call: Call, _ f: Finder, at t: Double) throws -> Tracking.Mark {
        let s = f.comp.size
        if let j = call["box"] {
            func bad() -> CommandError { CommandError("“box” is left, top, right and bottom in percent of the frame, like \"40, 25, 52, 48\", not \(Read.quoted(j)).") }
            var v: [Double], isSize = false
            if j.object != nil {
                func n(_ names: String...) -> Double? { names.lazy.compactMap { j.field($0).flatMap(Read.number)?.value }.first }
                guard let a = n("left", "x1", "x", "xmin"), let b = n("top", "y1", "y", "ymin") else { throw bad() }
                if let r = n("right", "x2", "xmax"), let d = n("bottom", "y2", "ymax") { v = [a, b, r, d] } else if let w = n("width", "w"), let h = n("height", "h") { v = [a, b, w, h]; isSize = true } else { throw bad() }
            } else {
                guard let n = Read.numbers(j) ?? Read.numbers(.string(j.array?.compactMap(\.text).joined(separator: ", ") ?? "")), n.count == 4 else { throw bad() }
                v = n.map(\.value)
            }
            // Parts of 1, and pixels of the frame, can't be mistaken for percent.
            if v.allSatisfy({ $0 >= 0 && $0 <= 1 }), v.contains(where: { $0 > 0 }) { v = v.map { $0 * 100 } } else if v.contains(where: { $0 > 100.5 }) {
                call.warn("“box” is in percent of the frame, so \(v.map(\.short).joined(separator: ", ")) was read as pixels of \(f.comp.width)×\(f.comp.height).")
                v = [v[0] / s.x, v[1] / s.y, v[2] / s.x, v[3] / s.y].map { $0 * 100 }
            }
            if !isSize, v[2] <= v[0] || v[3] <= v[1] {
                // A width that leaves the frame is none: then the sides were only swapped.
                isSize = v[0] + v[2] <= 101 && v[1] + v[3] <= 101
                if !isSize { v = [min(v[0], v[2]), min(v[1], v[3]), max(v[0], v[2]), max(v[1], v[3])] }
                call.warn("“box” is left, top, right, bottom. These were read as \(isSize ? "left, top, width and height" : "\(v.map(\.short).joined(separator: ", "))").")
            }
            if isSize { v[2] += v[0]; v[3] += v[1] }
            guard v[2] > v[0], v[3] > v[1], v[2] > 0, v[3] > 0, v[0] < 100, v[1] < 100 else { throw bad() }
            return Tracking.Mark(middle: Vec2(((v[0] + v[2]) / 200 - 0.5) * s.x, ((v[1] + v[3]) / 200 - 0.5) * s.y), size: Vec2((v[2] - v[0]) / 100 * s.x, (v[3] - v[1]) / 100 * s.y), at: t)
        }
        guard let j = call["point"], let spec = ClipProps.spec("position", .solid) else {
            throw CommandError("Say what to follow: “box” with left, top, right and bottom in percent of the frame as render_frame shows it, like \"40, 25, 52, 48\", “point” with its middle, or “follow”: \"face\" or \"person\".")
        }
        let m = try Read.value(j, spec, old: .point(.zero), name: "point", Read.Scene(frame: s, size: .zero), note: call.warn).point, one = min(s.x, s.y) / 10
        return Tracking.Mark(middle: m, size: Vec2(one, one), at: t)
    }

    /// The largest face, or the main person or thing. Without a moment the one in which it is seen best, while what goes along is there.
    private static func look(for what: String, _ k: Clip, _ at: Double?, near hung: [Clip], _ e: Evaluator, _ call: Call) throws -> Tracking.Mark {
        let a = max(k.start, hung.map(\.start).min() ?? k.start), b = min(k.end, hung.map(\.end).max() ?? k.end), (from, long) = b > a ? (a, b - a) : (k.start, k.duration)
        let times: [Double] = at.map { [$0] } ?? [0.02, 0.5, 0.25, 0.75, 0.12, 0.88].map { e.comp.snapToFrame(from + long * $0) }
        var best: (mark: Tracking.Mark, worth: Double)?
        for t in times {
            guard let r = try call.engine.tools.things(in: k, at: t, e), let b = r.faces.first ?? (what == "face" ? nil : r.subject), let mark = Tracking.mark(around: b, in: k, e, at: t) else { continue }
            if best == nil || mark.size.x * mark.size.y > best!.worth * 1.3 { best = (mark, mark.size.x * mark.size.y) }
        }
        guard let best else { throw CommandError("No \(what == "face" ? "face" : "person or main thing") was found in \(k.label)\(at.map { " at \(Show.time($0))" } ?? ""). Look at a render_frame and say where it is: “box” with left, top, right, bottom in percent, and “at”.") }
        return best.mark
    }

    // MARK: What goes along

    /// Of a title that is made of several clips those that the others hang on.
    private static func roots(_ clips: [Clip], _ c: Comp) -> [ID] {
        var out: [ID] = []
        for k in clips {
            let t = Titles.parts(k.id, c), all = t.isEmpty ? [k] : t
            for x in Carrier.of(all).map({ [$0] }) ?? all.filter({ x in !all.contains { $0.id == x.parent } }) where !out.contains(x.id) { out.append(x.id) }
        }
        return out
    }

    /// Lays clips on the thing or beside it, all of them as one.
    ///   - hair: what is above the box and belongs to it, in parts of its height. A face ends at the forehead.
    private static func put(_ ids: [ID], _ side: String, of m: Tracking.Mark, on null: Clip, hair: Double, _ c: inout Comp, _ p: Project) {
        var q = p
        _ = q.edit(c.id) { $0 = c }
        let all = ids.flatMap { id in [id] + c.clips.filter { $0.parent == id }.map(\.id) }, boxes = all.compactMap { id in c.clip(id).flatMap { k in Sizing.box(k, q, c, at: k.near(m.at)) } }
        guard let a = boxes.map(\.min.x).min(), let b = boxes.map(\.min.y).min(), let x = boxes.map(\.max.x).max(), let y = boxes.map(\.max.y).max() else { return }
        let gap = c.size.y * 0.015, half = Vec2((x - a + m.size.x) / 2 + gap, (y - b + m.size.y) / 2 + gap)
        let to = m.middle + (["above": Vec2(0, -half.y - m.size.y * hair), "below": Vec2(0, half.y), "left": Vec2(-half.x, 0), "right": Vec2(half.x, 0)][side] ?? .zero)
        // From where they hang.
        let w = Geometry.world(null, Evaluator(project: q, comp: c), time: m.at).inverse, v = w * SIMD4(to.x - (a + x) / 2, to.y - (b + y) / 2, 0, 0), by = Vec2(v.x.tidy, v.y.tidy)
        for id in ids {
            guard let i = c.index(id) else { continue }
            var s = c.clips[i].prop("position")
            s.value = .point(s.value.point + by)
            for n in s.keys.indices { s.keys[n].v = .point(s.keys[n].v.point + by) }
            c.clips[i].props["position"] = s
        }
    }

    /// The centers a name stands for: of an effect, of a mask.
    private static func places(of name: String, _ k: Clip, _ f: Finder) throws -> [Slot] {
        let mask = Easing.key(name).hasPrefix("mask")
        func center(_ e: Effect) -> Slot? {
            let l = EffectRegistry.shared[e.type]?.params.filter { $0.kind == .point && $0.unit == .percent && !$0.isLinked } ?? []
            return (l.first { ["center", "position", "source"].contains($0.id) } ?? l.first).map { Slot(owner: .effect(e.id), spec: $0, name: "\(e.type).\($0.id)") }
        }
        if !name.contains("."), !mask, let e = Finder.effect(name, k) {
            guard let s = center(e) else { throw CommandError("\(e.type) has no center that could go along: it works on the whole picture. With “mask” it can be kept to a part, and the mask goes along.") }
            return [s]
        }
        if !name.contains("."), mask ? k.masks.isEmpty : Finder.slot(name, k, note: { _ in }) == nil {
            let first = mask ? Show.call("add_mask", ["clip": .string(k.id), "shape": "ellipse"]) : Show.call("add_effect", ["clip": .string(k.id), "effect": .string(Words.known(name, [.filter])?.id ?? name)])
            throw CommandError("\(k.label) has no \(mask ? "mask" : "effect “\(name)”") that could go along. To put one on it: \(first).")
        }
        let s = try f.slot(mask && !name.contains(".") ? "mask.center" : name, k)
        guard s.spec.kind == .point, s.spec.unit == .percent, s.part == nil else { throw CommandError("“\(name)” is no place in the picture. Name an effect with a center, or \"mask\".") }
        return [s]
    }

    /// The movement as it is in the clip's own picture. With a start of its own it goes on from there, and what comes before stays.
    private static func write(_ found: Tracking.Found, _ s: Slot, on k: inout Clip, _ c: Comp, _ p: Project, goesOn: Bool) -> Int {
        let e = Evaluator(project: p, comp: c), clip = k
        let v = found.places.compactMap { q in Stage.placement(clip, e, time: q.t).flatMap { m in m.unproject(q.position).map { [($0.x / m.size.x + 0.5) * 100, ($0.y / m.size.y + 0.5) * 100] } } }
        guard v.count == found.places.count, let from = found.places.first?.t else { return 0 }
        var prop = s.prop(k)
        let old = goesOn ? prop.keys.filter { $0.t < from - clip.start - c.frame / 2 } : []
        prop.keys = old + Keyframe.through(v, step: c.frame, near: 0.4 / max(c.size.x, c.size.y) * 100) { .point(Vec2(v[$0][0].tidy, v[$0][1].tidy)) }.map { var q = $0; q.t += from - clip.start; return q }
        prop.expression = nil
        if prop.keys.count == 1 { prop.value = prop.keys[0].v; prop.keys = [] }
        s.set(prop, in: &k)
        return prop.keys.count
    }
}

extension Tools {
    /// The faces in the picture a clip shows at a moment, the largest first, and where its main person or thing is, in parts of the picture from its upper left corner.
    func things(in k: Clip, at t: Double, _ e: Evaluator) throws -> (faces: [CGRect], subject: CGRect?)? {
        guard let m = e.project.item(k.media), let f = pool.frame(m, project: e.project.id, at: e.pictureTime(k, at: t - k.start), viewer: "track", longSide: 1920) else { return nil }
        let faces: [CGRect] = try subjects.faces(of: f, film: nil, quick: false, device: engine.gpu.device).list.map { CGRect(x: $0.x - $0.across, y: $0.y - $0.down, width: 2 * $0.across, height: 2 * $0.down) }.sorted { $0.width * $0.height > $1.width * $1.height }
        guard faces.isEmpty, let mask = try subjects.subject(of: f, device: engine.gpu.device) else { return (faces, nil) }
        let w = mask.width, h = mask.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        mask.getBytes(&bytes, bytesPerRow: w, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        func box(_ rows: Range<Int>) -> CGRect? {
            var a = w, b = -1, top = h, low = -1
            for y in rows { for x in stride(from: 0, to: w, by: 2) where bytes[y * w + x] > 128 { a = min(a, x); b = max(b, x); top = min(top, y); low = max(low, y) } }
            return b > a && low > top ? CGRect(x: a, y: top, width: b - a, height: low - top) : nil
        }
        guard var r = box(0..<h) else { return (faces, nil) }
        // Legs and arms go their own ways; the upper part of a body says best where it is.
        if r.height > r.width * 1.2, let up = box(Int(r.minY)..<Int(r.minY + r.height * 0.45)) { r = up }
        return (faces, CGRect(x: r.minX / Double(w), y: r.minY / Double(h), width: r.width / Double(w), height: r.height / Double(h)))
    }
}
