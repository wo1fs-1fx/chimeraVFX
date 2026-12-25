import CoreGraphics
import EditCore
import EditRender
import Foundation

extension Op {
    private static let quality = Arg("quality", .choice(["small", "good", "high", "best"]), "high without it")

    static let outputOps: [Op] = [
        Op("render_frame", .output, .reads, "A picture of the video at a moment, and in words what is on screen. Look at your work with it", [
            Arg("at", .value, "The moment: seconds, \"0:03.5\", \"50%\", \"middle of c3\"; several like \"1, 4, 8\" come side by side. The middle without it", aliases: ["time", "t", "times", "second", "timestamp"]),
            Arg("width", .integer, "How wide the picture is, up to 1920; 960 without it", aliases: ["size", "resolution"]),
            Arg("file", .file, "Also saves it in full size there, as PNG or JPEG", aliases: ["path", "save", "output", "out"]),
            Arg("transparent", .flag, "Leaves the background out (PNG)"), .comp,
        ], aliases: ["preview", "screenshot", "render", "snapshot", "frame", "view_frame", "get_frame", "look"], order: ["at"], example: ["project": "trip", "at": 3.5], reading: { given, rest in
            // "clip": "c3": the middle of it
            if given["at"] == nil, let k = rest.keys.first(where: { ["clip", "clipid", "clipname", "of"].contains(Easing.key($0)) }), let c = rest[k]?.text { (given["at"], rest[k]) = (.string("middle of \(c)"), nil) }
        }, run: Output.frame),
        Op("contact_sheet", .output, .reads, "The whole video at a glance: one small picture for each shot, with times", [
            Arg("count", .integer, "How many pictures, evenly spread, instead of one for each shot", aliases: ["frames", "n"]), Arg("from", .time, "Only after this time"), Arg("to", .time, "Only before this time"), .comp,
        ], aliases: ["storyboard", "overview", "sheet", "filmstrip"], order: ["count"], example: ["project": "trip"], run: Output.sheet),
        Op("check", .output, .reads, "Looks for problems (black gaps, unreadable text, missing files, distorted sound) and says what is in the video. Do this before exporting", [
            Arg("quick", .flag, "Only what can be told without drawing the video"), .comp,
        ], aliases: ["validate", "lint", "review", "check_project"], example: ["project": "trip"], run: Output.check),
        Op("export_video", .output, .reads, "Writes the video to a file, in ~/Movies/chimeraEDIT without a path. Long ones go on in the background", [
            Arg("file", .file, "Where to: the whole path you were given, from the first /. Else a name", aliases: ["path", "output", "out", "name", "filename", "to_file"]),
            Arg("format", .choice(["mp4", "hevc", "prores", "prores4444", "gif", "png", "m4a", "wav", "srt", "vtt"]), "mp4 plays everywhere; png is a folder of frames; m4a and wav are sound only, srt and vtt the captions", aliases: ["codec", "type", "container"]),
            quality, Arg("size", .text, "4k, 1080p, 720p, 50% or 1280x720; the project's without it", aliases: ["resolution", "scale", "dimensions"]), Arg("fps", .number, "Frames per second; the project's without it", aliases: ["frame_rate"]),
            Arg("max_mb", .number, "The most megabytes an mp4 or hevc may have: it gets as good as fits, and smaller when that looks better", aliases: ["max_size", "limit", "megabytes", "mb", "max_megabytes"]),
            Arg("from", .time, "Start of the part to export", aliases: ["start"]), Arg("to", .time, "End of the part to export", aliases: ["end"]), Arg("audio", .flag, "false leaves the sound out", aliases: ["sound", "with_audio"]),
            Arg("transparent", .flag, "Without the background (prores4444, png, gif)", aliases: ["alpha"]), Arg("overwrite", .flag, "Replaces a file that is there already", aliases: ["replace", "force"]),
            Arg("wait", .number, "Seconds to wait for it to be done"), Arg("clip", .clips, "srt, vtt: the texts to write, when they aren't captions of add_captions", aliases: ["clips", "texts", "captions"]), .comp,
        ], aliases: ["export", "render_video", "save_video", "export_project", "make_video"], order: ["file", "format"], example: ["project": "trip", "quality": "high"], reading: { given, rest in
            // "to": "/Users/me/trip.mp4" is where the file goes.
            if let s = given["to"]?.text, s.contains("/") || Exporter.endings.contains((s as NSString).pathExtension.lowercased()) { given["to"] = nil; given["file"] = given["file"] ?? .string(s) }
            // "output": {"path": "a.mp4", "width": 640, "height": 360}
            if let o = given["file"].map(Call.unpacked)?.object, let op = Op.find("export_video") {
                given["file"] = nil
                for (k, v) in o { if let a = op.arg(k) { given[a.name] = given[a.name] ?? v } else { rest[k] = rest[k] ?? v } }
            }
            // "folder": "/Users/me/Desktop", "name": "trip"
            if let k = rest.keys.first(where: { ["folder", "directory", "dir", "outputfolder", "outputdirectory", "outputdir"].contains(Easing.key($0)) }), let d = rest[k]?.text, d.contains("/"), case let n = given["file"]?.text ?? "", !n.contains("/") { (given["file"], rest[k]) = (.string(d + "/" + n), nil) }
            if given["size"] == nil, let w = rest.keys.first(where: { Easing.key($0) == "width" }), let h = rest.keys.first(where: { Easing.key($0) == "height" }), let x = rest[w]?.text, let y = rest[h]?.text { (given["size"], rest[w], rest[h]) = (.string("\(x)x\(y)"), nil, nil) }
            else if given["size"] == nil, let one = rest.keys.first(where: { ["width", "height"].contains(Easing.key($0)) }), let x = rest[one].flatMap(Read.number) { (given["size"], rest[one]) = (.string("\(x.value.whole) \(Easing.key(one) == "width" ? "wide" : "high")"), nil) }
            // "video/mp4"
            if let s = given["format"]?.text, let i = s.lastIndex(of: "/") { given["format"] = .string(String(s[s.index(after: i)...])) }
            // "quality": "1080p" is a size.
            if given["size"] == nil, let q = given["quality"]?.text, q.contains(where: \.isNumber), Format.size(q) != nil || q.lowercased().hasSuffix("p") || Double(q) ?? 0 > 100 || Output.megabytes(q) != nil { (given["size"], given["quality"]) = (.string(q), nil) }
        }, run: Output.export),
        Op("export_status", .output, .none, "How far exports are", [Arg("export", .text, "Its id; the latest ones without it", aliases: ["id", "job"]), Arg("wait", .number, "Waits up to this many seconds for it to be done")],
           aliases: ["get_export", "exports", "list_exports"], order: ["export"], example: ["export": "k7pm", "wait": 20], run: Output.status),
        Op("cancel_export", .output, .none, "Stops an export", [Arg("export", .text, "Its id; the one that runs without it", aliases: ["id", "job"])],
           aliases: ["stop_export"], order: ["export"], example: ["export": "k7pm"], run: Output.cancel),
        Op("create_effect", .output, .none, "Makes an effect, generator or transition of your own from a Metal function. It is checked and then works like the built-in ones (guide with topic shaders)", [
            .need("definition", .object, "{\"id\", \"name\", \"kind\": \"filter\", \"category\", \"about\", \"params\": […], \"shader\": \"float4 effect(FX fx, P p) {…}\"}", aliases: ["effect", "json", "def"]),
        ], aliases: ["save_effect", "make_effect", "write_effect", "new_effect"], order: ["definition"],
           example: ["definition": ["id": "warmLight", "name": "Warm Light", "category": "color", "about": "Warms the bright parts", "params": [["id": "amount", "def": 50, "range": [0, 100]]], "shader": "float4 effect(FX fx, P p) { float4 c = fx.src(fx.uv); c.rgb *= mix(float3(1), float3(1.1, 1.0, 0.85), p.amount / 100); return c; }"]], run: Output.create),
        Op("delete_custom_effect", .output, .none, "Deletes an effect that was made with create_effect", [.need("effect", .text, "Its id", aliases: ["id", "name"])],
           order: ["effect"], example: ["effect": "warmLight"], run: Output.delete),
    ]
}

/// Commands that show, check and write the video.
enum Output {
    // MARK: Pictures

    /// Everything on screen at a moment, from front to back, for those who can't see the picture.
    static func scene(_ p: Project, _ c: Comp, at t: Double) -> String {
        let on = Exporter.visible(c).filter { $0.contains(t) && !Check.isHeard($0, p) }.sorted { $0.lane > $1.lane }
        let floor = Output.floor(p, c, at: t), lost = on.filter { $0.lane < floor }, e = Evaluator(project: p, comp: c)
        let bare = on.filter { $0.lane >= floor && isBare($0, p, at: t) }
        let pictures = on.filter { k in k.lane >= floor && !bare.contains { $0.id == k.id } }.map { k -> String in
            let o = e.value(k, "opacity", at: t - k.start).number
            let see = k.spec("opacity") != nil && o < 99 ? ", \(Int(o.rounded()))% visible" : "", fx = Show.worn(k)
            let inside = k.matte.flatMap { m in c.clip(m.clip).map { "\(m.inverted ? " outside" : " only inside") \($0.label)" } } ?? ""
            let with = "\(inside.isEmpty ? "" : ", shown\(inside)")\(fx.isEmpty ? "" : ", with \(fx.joined(separator: " + "))")"
            if k.kind == .adjustment { return "\(k.label) changes everything below\(with)" }
            guard let b = Sizing.box(k, p, c, at: t, e) else { return "\(k.label) (\(k.what), not visible)" }
            let w = b.max.x - b.min.x, h = b.max.y - b.min.y, covers = b.min.x <= -c.size.x / 2 + 2 && b.max.x >= c.size.x / 2 - 2 && b.min.y <= -c.size.y / 2 + 2 && b.max.y >= c.size.y / 2 - 2
            let place = covers && isClear(k) ? "all over the frame, and what is behind it shows through" : covers ? Sizing.fills(k, p, c, at: t, e) ? "fills the frame" : "is turned, so the corners of the frame are empty" : "\(Int(w.rounded()))×\(Int(h.rounded())) px, \(spot(Vec2((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2), c.size))"
            return "\(k.label) (\(k.what)) \(place)\(see)\(with)"
        }
        let sounds = heard(p, c, at: t).sorted { $0.lane > $1.lane }
        let list = pictures.isEmpty ? "nothing is on screen" : pictures.joined(separator: "; ")
        return "From front to back: \(list).\(bare.isEmpty ? "" : " Nothing is seen in \(Finder.some(bare, 5)) there.")\(lost.isEmpty ? "" : " Hidden behind that: \(Finder.some(lost, 5)).")\(sounds.isEmpty ? "" : " Sound: \(sounds.map(\.label).joined(separator: ", ")).")"
    }

    /// Whether nothing is seen in a group at a moment: it is empty there, or what is in it is off, clear or on a hidden lane.
    private static func isBare(_ k: Clip, _ p: Project, at t: Double, deep: Int = 0) -> Bool {
        guard k.kind == .comp, let c = p.comp(k.comp), c.background.a < 0.01, deep < 9 else { return false }
        let s = k.sourceTime(at: t - k.start), e = Evaluator(project: p, comp: c)
        return Exporter.visible(c).filter { $0.contains(s) }.allSatisfy { x in
            x.kind == .adjustment || Timeline.isGap(x) || x.spec("opacity") != nil && e.value(x, "opacity", at: s - x.start).number < 0.5 || isBare(x, p, at: s, deep: deep + 1)
        }
    }

    /// The lane of what fills the frame at a moment. Below it nothing is seen.
    static func floor(_ p: Project, _ c: Comp, at t: Double) -> Int { Exporter.visible(c).filter { Check.hides($0, at: t, p, c) }.map(\.lane).max() ?? .min }

    /// What is heard at a moment. A hidden lane is, “solo” only counts among clips with sound, and a group is heard while something in it is.
    private static func heard(_ p: Project, _ c: Comp, at t: Double, deep: Int = 0) -> [Clip] {
        let solo = c.clips.contains { $0.solo && $0.enabled && $0.kind.hasAudio }
        return c.clips.filter { k in
            guard k.contains(t), !solo || k.solo, p.isHeard(k, in: c) else { return false }
            return k.kind != .comp || deep < 9 && p.comp(k.comp).map { !heard(p, $0, at: k.sourceTime(at: t - k.start), deep: deep + 1).isEmpty } ?? false
        }
    }

    /// Audio bars or snow are as large as the frame and hide nothing.
    static func isClear(_ k: Clip) -> Bool { k.kind == .solid && k.prop("color").value.color.a <= 0.01 && !k.effects.contains { Adding.filling.contains($0.type) } }

    /// "in the lower left"
    private static func spot(_ q: Vec2, _ size: Vec2) -> String {
        let x = q.x / size.x, y = q.y / size.y, h = x < -0.17 ? "left" : (x > 0.17 ? "right" : ""), v = y < -0.17 ? "top" : (y > 0.17 ? "bottom" : "")
        return h.isEmpty && v.isEmpty ? "in the middle" : "at the \([v, h].filter { !$0.isEmpty }.joined(separator: " "))"
    }

    /// "On the cuts: Glitch Cut at 3 of 7 (…)." Pictures of the shots don't show it, and eight of nine models that looked at their work this way went on
    /// to report a glitch at every second cut that was at all of them.
    static func cuts(_ c: Comp) -> String? {
        let row = Timeline.lane(0, of: c).filter { !Timeline.isGap($0) }, joints = zip(row, row.dropFirst()).filter { abs($0.end - $1.start) < c.frame / 2 }.map(\.1)
        guard !joints.isEmpty else { return nil }
        let on = Dictionary(Timeline.transitions(c).compactMap { w in w.from == nil ? nil : w.to.map { ($0, w.transition.type) } }) { a, _ in a }
        var kinds: [(name: String, at: [String])] = []
        for k in joints {
            guard let t = on[k.id], case let n = EffectRegistry.shared[t]?.name ?? t else { continue }
            if let i = kinds.firstIndex(where: { $0.name == n }) { kinds[i].at.append(Show.time(k.start)) } else { kinds.append((n, [Show.time(k.start)])) }
        }
        if kinds.isEmpty { return joints.count == 1 ? "The cut is a plain one." : "\(joints.count == 2 ? "Both" : "All \(joints.count)") cuts are plain ones." }
        let with = kinds.reduce(0) { $0 + $1.at.count }, list = kinds.prefix(5).map { k in
            k.at.count == joints.count ? "\(k.name) at \(joints.count == 1 ? "the only one" : "all \(joints.count)")" : "\(k.name) at \(k.at.count) of \(joints.count) (\(k.at.prefix(8).joined(separator: ", "))\(k.at.count > 8 ? "…" : ""))"
        }
        return "On the cuts: \(list.joined(separator: ", ")).\(with == joints.count ? "" : with == joints.count - 1 ? " The other one is plain." : " The others are plain.")"
    }

    /// The transition that is on screen at a moment, in words. A picture in the middle of one is torn, and was described as "screenshot, document".
    private static func passing(_ c: Comp, at t: Double) -> String? {
        guard let w = Timeline.transitions(c, near: t).first(where: { t > $0.start + c.frame / 2 && t < $0.end - c.frame / 2 }) else { return nil }
        let n = EffectRegistry.shared[w.transition.type]?.name ?? w.transition.type, a = w.from.flatMap { c.clip($0) }, b = w.to.flatMap { c.clip($0) }
        // Where nothing follows it is a fade, and the picture is dark because of that.
        if a == nil || b == nil, ["crossfade", "dipToColor"].contains(w.transition.type) {
            let color = Show.dip(w.transition)
            return "\((a ?? b)?.label ?? "The picture") is fading \(a == nil ? "in\(color.map { " from \($0)" } ?? "")" : color.map { "to \($0)" } ?? "out") there, from \(Show.time(w.start)) to \(Show.time(w.end))."
        }
        return "It is in the middle of \(n)\(a == nil || b == nil ? ", at the \(a == nil ? "start" : "end") of \((a ?? b)?.label ?? "a clip")" : ", from \(a?.label ?? "") to \(b?.label ?? "")")."
    }

    /// The middle of the video, or of the shot that is on then: the middle of a montage with an even number of shots is a cut.
    static func middle(_ c: Comp) -> Double {
        let t = c.duration / 2, row = Timeline.lane(0, of: c).filter { !Timeline.isGap($0) }
        guard row.count > 1, let k = row.first(where: { $0.contains(t) }), passing(c, at: t) != nil || t - k.start < c.frame * 1.5 else { return t }
        return k.start + k.duration / 2
    }

    private static func tell(_ list: [ID: String], _ c: Comp, _ call: Call) {
        for (id, e) in list.sorted(by: { $0.key < $1.key }).prefix(6) { call.warn("\(Check.whose(id, c).name): \(e)") }
    }

    static func frame(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p).here(), c = f.comp
        guard !c.clips.isEmpty else { throw CommandError("“\(p.name)” is empty: there is nothing to see yet. Add something with add_clip or add_text.") }
        let times = call["at"].map(Read.several) ?? []
        if times.count > 1 {
            if times.count > 36 { call.warn("Only the first 36 of the \(times.count) moments.") }
            return try sheet(p, c, try times.prefix(36).map { try f.time($0, "at") }, call, width: call.integer("width", 64...1920), saves: true)
        }
        var t = try times.first.map { try f.time($0, "at") } ?? f.open?.playhead ?? middle(c)
        guard t > -1e-6 else { throw CommandError("“at” is before the start. For a moment before the end write \"end-\((-t).short)\".") }
        if t > c.duration { call.warn("The video is only \(Show.time(c.duration)) long; this is its last frame.") }
        t = t.clamped(0, max(0, c.duration - c.frame))
        let side = try call.integer("width", 64...1920) ?? 960, clear = try call.flag("transparent") ?? false, tools = call.engine.tools
        // The width as asked, also for upright videos up to a sensible height.
        let long = c.width >= c.height ? side : min(1400, side * c.height / c.width)
        let r = try tools.frame(p, c.id, at: t, side: long, transparent: clear)
        tell(r.problems, c, call)
        tell(r.notes, c, call)
        for w in Effects.waiting(p, where: { $0.contains(t) }) where w.comp.id == c.id { call.warn(w.item(p, clips: true).line) }
        let there = scene(p, c, at: t), passes = passing(c, at: t), seen = there.contains("nothing is on screen") ? "" : passes.map { " \($0)" } ?? " What can be made out in it: \(Media.words(Analysis.see(r.image)))."
        // (Many videos are called like their title, which “City Night” at 0:06 was taken for.)
        var text = "The project “\(p.name)” at \(Show.time(t)) of \(Show.time(c.duration)), shown \(r.image.width)×\(r.image.height) (the frame is \(c.width)×\(c.height)). \(there)\(seen)"
        var data: [String: JSON] = ["time": .number(t.tidy)]
        if let url = try save(call, at: call.has("at") ? [t] : [], { try tools.frame(p, c.id, at: t, side: max(c.width, c.height), transparent: clear).image }) {
            text += " Saved in full size to \(url.path)."
            data["file"] = .string(url.path)
        }
        return CommandResult(text, project: p.id, data: .object(data), picture: try Tools.encode(r.image, png: clear))
    }

    /// Writes a picture to where “file” says, if it does.
    private static func save(_ call: Call, at t: [Double], _ picture: () throws -> CGImage) throws -> URL? {
        guard var path = try call.text("file").map(Tools.plain), !["false", "no", "none"].contains(path.lowercased()) else { return nil }
        // (In a folder the next moment was written over the one before it.)
        let name = "\(Slug.make(try call.project().name))\((t.count > 4 ? [t[0], t[t.count - 1]] : t).map { "-\((($0 * 100).rounded() / 100).short)s" }.joined()).png"
        // "file": true wants one, wherever.
        if ["true", "yes"].contains(path.lowercased()) { path = name }
        // "file": "trip.mp4" means the video, and this would be written over it.
        guard ["", "png", "jpg", "jpeg", "heic", "tif", "tiff"].contains((path as NSString).pathExtension.lowercased()) else {
            call.warn("“file” is where this one picture is saved, so it ends in .png or .jpg. Nothing was written to “\((path as NSString).lastPathComponent)”; export_video makes the video.")
            return nil
        }
        var url = try file(path, "png", call, name: name)
        if !["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) { url.appendPathExtension("png") }
        let i = try picture(), wanted = url.lastPathComponent
        url = try Exporter.picture(url, keep: { (try? used($0, call)) != nil }) { try RenderEngine.write(i, to: $0) }
        if url.lastPathComponent != wanted { call.warn("There already is a “\(wanted)”, so this one is “\(url.lastPathComponent)”.") }
        return url
    }

    static func sheet(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p).here(), c = f.comp
        guard !c.clips.isEmpty else { throw CommandError("“\(p.name)” is empty: there is nothing to see yet.") }
        let a = try f.moment("from") ?? 0, b = min(try f.moment("to") ?? c.duration, c.duration)
        guard b > a else { throw CommandError("“to” has to be after “from”, and the video is \(Show.time(c.duration)) long.") }
        let shots = Timeline.lane(0, of: c).filter { $0.end > a + 1e-6 && $0.start < b - 1e-6 }
        func even(_ n: Int) -> [Double] {
            let step = (b - a) / Double(n)
            return (0..<n).map { a + (Double($0) + 0.5) * step }
        }
        if let n = try call.integer("count", 1...60) { return try sheet(p, c, even(n), call) }
        /// The middle of a shot, or the moment when a title that comes in it can be read.
        let words = c.clips.filter { Check.isText($0, c) && $0.notes != Structure.note }.map { $0.start + $0.duration / 2 }
        func best(_ k: Clip) -> Double {
            let x = max(a, k.start), y = min(b, k.end), middle = (x + y) / 2
            return words.filter { $0 > x && $0 < y }.min { abs($0 - middle) < abs($1 - middle) } ?? middle
        }
        // One for each shot; long single shots get a few.
        if shots.count >= 4, shots.count <= 40 { return try sheet(p, c, shots.map(best), call) }
        return try sheet(p, c, even(shots.count > 40 ? 40 : 12), call)
    }

    /// - Parameter saves: “file” was understood as the place for this picture.
    private static func sheet(_ p: Project, _ c: Comp, _ at: [Double], _ call: Call, width: Int? = nil, saves: Bool = false) throws -> CommandResult {
        let times = at.map { $0.clamped(0, max(0, c.duration - c.frame)) }, wide = c.width >= c.height
        let columns = min(times.count, times.count <= 4 ? (wide ? 2 : 4) : (wide ? 4 : 7))
        call.progress(0.05, "Drawing \(Read.count(times.count, "picture"))")
        var lacks: [ID: String] = [:]
        let i = try Exporter.contactSheet(p, comp: c.id, times: times, columns: columns, width: width ?? (wide ? 1280 : 1120), engine: call.engine.tools.engine) { lacks.merge($0) { a, _ in a } }
        tell(lacks, c, call)
        // The lines and boxes of a title go without saying.
        let extras = Set(Titles.all(c).joined().filter { $0.kind != .text }.map(\.id)), shown = Exporter.visible(c).filter { $0.kind != .adjustment && !extras.contains($0.id) && !Check.isHeard($0, p) }
        func seen(_ t: Double) -> String { let floor = floor(p, c, at: t); return shown.filter { $0.contains(t) && $0.lane >= floor && !isBare($0, p, at: t) }.sorted { $0.lane < $1.lane }.map(\.label).joined(separator: " + ") }
        // Pictures of the same clips in a row are one line.
        var what: [(from: Int, to: Int, what: String)] = []
        for (n, t) in times.enumerated() { let s = seen(t); if let l = what.last, l.what == s { what[what.count - 1].to = n } else { what.append((n, n, s)) } }
        let lines = what.map { w -> String in "\(w.from + 1)\(w.to > w.from ? "–\(w.to + 1)" : ""). \(w.to > w.from ? Show.span(times[w.from], times[w.to]) : Show.time(times[w.from])): \(w.what.isEmpty ? "nothing" : w.what)" }
        var data: [String: JSON] = ["times": .array(times.map { .number($0.tidy) })], text = "“\(p.name)” (\(Show.time(c.duration))) in \(times.count) pictures, from left to right and top to bottom:\n\(lines.joined(separator: "\n"))\(cuts(c).map { "\n\($0)" } ?? "")"
        if saves, let url = try save(call, at: times, { i }) {
            text += "\nSaved side by side as one picture: \(url.path). For one in full size name one moment."
            data["file"] = .string(url.path)
        }
        return CommandResult(text, project: p.id, data: .object(data), picture: try Tools.encode(i))
    }

    // MARK: check

    static func check(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p), c = f.comp, quick = try call.flag("quick") ?? false
        guard !c.clips.isEmpty else { throw CommandError("“\(p.name)” is empty: there is nothing to check yet.") }
        var q = p
        q.main = c.id
        var list = Check.structure(q, dropped: call.engine.dropped(of: q.id))
        if !quick { list += Check.senses(q, c, call.engine.tools, progress: call.progress) }
        // (The part that is set for the export stays where it is when the video gets shorter.)
        if c.id == p.main, let a = c.rangeIn, a > c.duration - c.frame { list.insert(Check.Item(text: "Nothing of it can be exported: the “range” of the project begins at \(Show.time(a)), and the video ends at \(Show.time(c.duration)).", fix: ["op": "update_project", "project": .string(p.id), "range": "all"]), at: 0) }
        // What may be missing is asked for at the end, where it is answered before anything else.
        let bad = list.filter { $0.level == .problem }, idle = bad.isEmpty ? Check.unused(q, call.engine.dropped(of: q.id)) : nil, hints = list.filter { $0.level == .hint && $0.text != idle?.text }
        func lines(_ l: [Check.Item]) -> String { l.prefix(20).map { "- \($0.line)" }.joined(separator: "\n") + (l.count > 20 ? "\n- and \(l.count - 20) more" : "") }
        // (After "No problems found" five of nine went on to the export, with a song that stopped after two seconds and plain cuts for the crossfades they
        // had been asked for. What there is can be held against that.)
        let head = bad.isEmpty ? "Nothing is broken in “\(p.name)”\(quick ? ", as far as can be told without drawing it" : "")." : "\(Read.count(bad.count, "problem")) in “\(p.name)”:\n\(lines(bad))"
        let asked = [idle.map { i in
            let ids = i.fix?["media"]?.text?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? [], one = ids.count == 1
            return "\(Read.list(ids.compactMap { p.item($0)?.label })) \(one ? "isn't" : "aren't") in the video: \(Show.call("add_clip", ["project": .string(p.id), "media": .string(ids.joined(separator: ", "))])) puts \(one ? "it" : "them") there."
        }, Check.plainCut(p, c)].compactMap { $0 }.map { "- \($0.prefix(1).uppercased() + $0.dropFirst())" }
        // (Small models that were asked put a forgotten crossfade in eight times out of eight, and those that were told “if something is missing, add it” twice.
        // What was finished they exported as often as before.)
        let file = "\(Show.call("export_video", ["project": .string(p.id)])) writes the file."
        // (Of a part that is set for the export the file has only that.)
        let long = c.id == p.main ? min(c.rangeOut ?? c.duration, c.duration) - (c.rangeIn ?? 0) : c.duration
        let end = asked.isEmpty ? "Is it as it was asked for: \(Show.long(long)) long, with these pictures, cuts, words and sounds? Then it is done: \(file) If not, change that first."
                                : "Is something missing that was asked for?\n\(asked.joined(separator: "\n"))\nWhen nothing is missing any more, the video is done: \(file)"
        let tail = bad.isEmpty ? "\nThis is in it:\n\(Contents.lines(p, c))\n\(end)" : cuts(c).map { "\n\($0)" } ?? ""
        return CommandResult(head + (hints.isEmpty ? "" : "\nWorth a look:\n\(lines(hints))") + tail, project: p.id, data: ["problems": .num(bad.count), "items": .array(list.prefix(40).map(\.json))])
    }

    // MARK: Export

    /// Where a file goes: a full path, or a name in the usual folder.
    private static func file(_ path: String, _ ending: String, _ call: Call, name: String? = nil) throws -> URL {
        // "file:///Users/me/trip.mp4", or in quotation marks
        let path = Tools.plain(path), s = Tools.own(path)
        if s != (path as NSString).expandingTildeInPath { call.warn("There is no “\((path as NSString).pathComponents[2])” on this Mac, so it went to the folder of its user, \(NSHomeDirectory()).") }
        guard !s.trimmingCharacters(in: .whitespaces).isEmpty else { throw CommandError("“file” is empty.") }
        var u = s.hasPrefix("/") ? URL(fileURLWithPath: s).standardizedFileURL : Exports.folder.appendingPathComponent(s).standardizedFileURL
        var folder: ObjCBool = false
        if path.hasSuffix("/") || FileManager.default.fileExists(atPath: u.path, isDirectory: &folder) && folder.boolValue && ending != "" { u = u.appendingPathComponent(try name ?? Slug.make(call.project().name)) }
        if u.pathExtension.isEmpty, !ending.isEmpty { u = u.appendingPathExtension(ending) }
        return u
    }

    /// Whose file it is that is there, when it is one that somebody gave: nothing is ever written over those.
    private static func used(_ u: URL, _ call: Call) throws -> String? {
        let p = try call.project()
        return call.engine.host.store.user(of: u, now: p).map { "“\(u.lastPathComponent)” is used in \($0.id == p.id ? "this project" : "the project “\($0.name)”")" }
    }

    private static let formats: [String: ExportSettings.Format] = ["mp4": .h264, "hevc": .hevc, "prores": .prores422, "prores4444": .prores4444, "gif": .gif, "png": .png, "m4a": .m4a, "wav": .wav]
    private static let words = ["libx264": "mp4", "x264": "mp4", "avc1": "mp4", "libx265": "hevc", "proreshq": "prores", "proresks": "prores", "jpg": "png", "jpeg": "png", "h264": "mp4", "avc": "mp4", "video": "mp4", "m4v": "mp4", "h265": "hevc", "x265": "hevc", "mov": "prores", "prores422": "prores", "alpha": "prores4444", "pngsequence": "png", "frames": "png", "images": "png", "sequence": "png",
                                "aac": "m4a", "audio": "m4a", "mp3": "m4a", "wave": "wav", "animatedgif": "gif"]

    static func export(_ call: Call) throws -> CommandResult {
        let p = try call.project(), f = try call.finder(p), c = f.comp
        guard !c.clips.isEmpty else { throw CommandError("“\(p.name)” is empty: there is nothing to export yet.") }
        var s = ExportSettings()
        let path = try call.text("file").map(Tools.plain), ending = ((path ?? "") as NSString).pathExtension.lowercased()
        // "format": "vertical", as create_project has it: that is about the frame.
        let shape = call["format"]?.text.flatMap { s in formats[s.lowercased()] == nil && words[Easing.key(s)] == nil && !captions.contains(s.lowercased()) && Format.size(s) != nil ? s : nil }
        if let shape { _ = try size(shape, c, p, again: { call.again(["format": .null, "size": .string($0)]) }) }
        let named = try shape != nil ? nil : call.choice("format", (formats.keys + captions).sorted(), also: words)
        if captions.contains(named ?? ending) { return try subtitles(call, call.has("clip") ? f : f.here(), path, named ?? ending) }
        // The ending of the file says it as well.
        let byFile = formats[ending] != nil ? ending : words[ending]
        let format = named ?? byFile ?? "mp4"
        s.format = formats[format] ?? .h264
        if let w = call["format"]?.text, ["mp3", "jpg", "jpeg"].contains(Easing.key(w)) { call.onceDone("“\(w)” can't be written here, so it is \(format).") }
        s.quality = try call.choice("quality", ExportSettings.Quality.allCases.map(\.rawValue), also: ["low": "small", "medium": "good", "draft": "small", "normal": "good", "max": "best", "maximum": "best", "highest": "best", "lossless": "best"]).flatMap(ExportSettings.Quality.init) ?? .high
        // [1280, 720] or {"width": 1280, "height": 720}
        let sides = call["size"].flatMap { $0.text == nil ? Read.numbers($0) : nil } ?? []
        var most = try call.text("max_mb").flatMap(megabytes) ?? call.number("max_mb"), rate = try call.number("fps")
        var asked = try sides.count == 2 ? "\(sides[0].value.whole)x\(sides[1].value.whole)" : call.text("size") ?? shape
        // "size": "20MB" is about the file and not about the picture, "1080p, max 20 MB" about both.
        if let z = asked, let m = megabytes(z) {
            let rest = z.replacingOccurrences(of: #"[\s,]*(\b(max(imum)?|under|below|up to|at most|less than|at|about|around|with)\s*)?"# + bytes, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .alphanumerics.inverted)
            if rest.contains(where: \.isNumber) || Format.size(rest) != nil {
                call.warn(most == nil ? "“\(z)” was read as \"size\": \"\(rest)\" and \"max_mb\": \(m.short)." : "“max_mb” was sent too, so only “\(rest)” was taken of “\(z)”.")
                asked = rest
            } else {
                call.warn(most == nil ? "“\(z)” says how large the file may be, so it was read as \"max_mb\": \(m.short)." : "“size” is about the picture and “\(z)” about the file. For that “max_mb” was sent too, so “size” was left out.")
                asked = nil
            }
            most = most ?? m
        }
        if let z = asked, let (n, rest) = Format.rate(z) {
            if rate != n { call.warn(rate.map { "“fps” is \($0.short), so the \(n.short) in “\(z)” was left out." } ?? "“\(z)” was read as \(rest.isEmpty ? "" : "“\(rest)” with ")\(n.short) frames per second.") }
            (rate, asked) = (rate ?? n, rest.isEmpty ? nil : rest)
        }
        if let z = asked, let n = Double(z), n > 1, n <= 100 {
            let part = n > 4 ? "\(z)%" : "\(z)x"
            throw CommandError("“size”: \(z) can mean two things. For \(n > 4 ? part : "\(z) times the size") of the frame: \(call.again(["size": .string(part)])). For a file of \(z) MB: \(call.again(["size": .null, "max_mb": .number(n)])).")
        }
        if let z = asked {
            let r = try size(z, c, p, note: call.warn, again: { call.again(["size": .string($0)]) }), shape = Double(r.w) / Double(r.h), own = Double(c.width) / Double(c.height)
            s.width = r.w; s.height = r.h
            // Another shape is made with bars. Who sends one wants the video in it, and nobody looks at a file.
            if abs(shape / own - 1) > 0.02 {
                call.warn("\(r.w)×\(r.h) has another shape than the video (\(c.width)×\(c.height)), so the file has bars \(shape > own ? "left and right" : "at the top and the bottom"). To fill it: \(Show.call("update_project", ["project": .string(p.id), "format": .string("\(r.w)x\(r.h)")])), look at it with contact_sheet, and export it without “size”.")
            }
        }
        if let r = rate { guard r >= 1, r <= 240 else { throw CommandError("“fps” can be 1 to 240.") }; s.fps = FrameRate(r).value }
        s.from = try f.here().moment("from")
        s.to = try f.moment("to")
        if let a = s.from, a >= c.duration { throw CommandError("“from” is after the end: the video is \(Show.time(c.duration)) long.") }
        if let b = s.to, b <= s.from ?? 0 { throw CommandError("“to” has to be after “from”.") }
        // The part that is set in the project holds where the call names none. (That of a group can't be seen or changed from here.)
        if c.id != p.main { (s.from, s.to) = (s.from ?? 0, s.to ?? c.duration) }
        if s.from == nil && c.rangeIn != nil || s.to == nil && c.rangeOut != nil {
            let a = s.from ?? c.rangeIn ?? 0, b = min(s.to ?? c.rangeOut ?? c.duration, c.duration), set = "the “range” of the project is \(Show.span(c.rangeIn ?? 0, c.rangeOut ?? c.duration))"
            guard b - a > c.frame / 2 else {
                let other = s.from != nil ? "“from” is \(Show.time(a))" : s.to != nil ? "“to” is \(Show.time(b))" : "the video ends at \(Show.time(c.duration))"
                throw CommandError("There is nothing to export: \(set), and \(other). To take the range away: \(Show.call("update_project", ["project": .string(p.id), "range": "all"])). Then export it again.")
            }
            if b - a < c.duration - c.frame { call.onceDone("Only \(Show.span(a, b)) of it is in the file, because \(set).") }
        }
        s.audio = try call.flag("audio") ?? true
        if let m = most {
            guard [.h264, .hevc].contains(s.format) else { throw CommandError("“max_mb” works for mp4 and hevc, not for \(format).") }
            guard m > 0, m < 1e6 else { throw CommandError("“max_mb” is how many megabytes the file may have, like 25.") }
            s.most = Int(m * 1_000_000)
        }
        s.transparent = try call.flag("transparent") ?? false
        if s.transparent, ![.prores4444, .png, .gif].contains(s.format) {
            guard named == nil, byFile == nil else { throw CommandError("\(format) can't be transparent. Use prores4444, png or gif.") }
            s.format = .prores4444
            call.warn("Only a few formats can be transparent, so it is written as ProRes 4444.")
        }
        let end = Exporter.ending(s.format)
        var url = try file(path ?? (p.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")), s.format == .png ? "" : end, call)
        let own = url.pathExtension.lowercased(), isEnding = Exporter.endings.contains(own)
        if s.format == .png {
            let isPhoto = ["jpg", "jpeg"].contains(own)
            if isEnding || isPhoto { url.deletePathExtension() }
            if isPhoto { call.onceDone("Every frame is a png of its own, in this folder. One picture alone: \(Show.call("render_frame", ["project": .string(p.id), "at": 1, "file": .string(path ?? "")])).") }
        } else if own != end {
            url = (isEnding ? url.deletingPathExtension() : url).appendingPathExtension(end)
            if isEnding { call.onceDone("The file ends in .\(end) instead of .\(own), to fit what is in it.") }
        }
        // Frames get a folder of their own in one that was named and has other things in it.
        let shares = path != nil && s.format == .png && Replaced(url).isEmpty && contents(url)?.isEmpty == false
        if shares { url.appendPathComponent(Exporter.fileName(p, comp: c.id, s)) }
        let (place, over) = try free(url, named: path != nil, other: shares || isEnding && own != end && s.format != .png, call)
        if let path, !["/", "~", "file:"].contains(where: path.hasPrefix) { call.warn("“file” is no full path, so it is in the usual folder. If you were told another place, export it again with the full path.") }
        let bad = Check.structure(p, dropped: call.engine.dropped(of: p.id)).filter { $0.level == .problem }
        bad.prefix(4).forEach { call.warn($0.line) }
        if bad.count > 4 { call.warn("There are \(bad.count - 4) more problems; check lists them all.") }
        if let u = Check.unused(p, call.engine.dropped(of: p.id)), u.level == .hint { call.warn(u.line) }
        let wait = try patience(call) ?? call.engine.patience, x = call.engine.exports
        if let d = call.draft {
            // Nothing leaves the house before the whole batch is safe.
            let id = Exports.newID()
            // (It shows what there is at this step. What comes after it belongs to the next file.)
            d.afterwards { [s] in _ = x.start(p, comp: c.id, to: place, over: over, s, who: call.who, id: id); return nil }
            return CommandResult("Export \(id) starts when the batch is saved. It will be \(place.url.path); export_status tells how far it is.", project: p.id, data: ["export": .string(id), "file": .string(place.url.path)])
        }
        let job = x.start(p, comp: c.id, to: place, over: over, s, who: call.who), now = x.wait(job.id, wait, news: call.progress) ?? job
        return report(now, call, p.id)
    }

    /// What people see in a folder; nil when it is none.
    private static func contents(_ u: URL) -> [String]? { (try? FileManager.default.contentsOfDirectory(atPath: u.path))?.filter { !$0.hasPrefix(".") } }

    /// The place itself, when nothing is there yet or it may be replaced; else the same with a number. The name is kept, for the file can come much later.
    /// - Parameter other: it isn't the one that was asked for: the ending is another, or it is a folder in the one that was named. What is there nobody has named.
    /// - Returns: `over` when what is there may go.
    private static func free(_ url: URL, named: Bool, other: Bool, _ call: Call) throws -> (place: Exporter.Promise, over: Bool) {
        // An empty folder was made for this.
        func isBare(_ u: URL) -> Bool { contents(u)?.isEmpty == true }
        let isThere = FileManager.default.fileExists(atPath: url.path) && !isBare(url), used = isThere ? try used(url, call) : nil, over = try call.flag("overwrite") ?? false
        let mine = !other || call.engine.exports.all.contains { $0.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path }
        // (Also what another export is about to write there: this one comes after it.)
        if over, used == nil, mine { return (Exporter.keep(url, itself: true), true) }
        let place = Exporter.keep(url, mine: isBare), free = place.url
        if over, isThere {
            guard let used else {
                call.warn("There already is a “\(url.lastPathComponent)”, which is not the file you named, so this one is “\(free.lastPathComponent)”. To replace it: \(call.again(["file": .string(url.path)])).")
                return (place, false)
            }
            throw CommandError("\(used), so nothing is written over it. Take another name: \(call.again(["file": .string(free.path), "overwrite": .null])).")
        }
        if free != url, named { call.warn(used.map { "\($0), so this one is “\(free.lastPathComponent)”." } ?? "\(isThere ? "There already is a" : "Another export writes") “\(url.lastPathComponent)”, so this one is “\(free.lastPathComponent)”. \(mine ? "Send \"overwrite\": true to replace it." : "To replace it: \(call.again(["file": .string(url.path), "overwrite": true])).")") }
        return (place, false)
    }

    private static let captions = ["srt", "vtt"]

    /// The captions as a file of their own, for players and websites that show them themselves.
    private static func subtitles(_ call: Call, _ f: Finder, _ path: String?, _ ending: String) throws -> CommandResult {
        let p = f.project, from = try f.moment("from") ?? 0, to = try f.moment("to") ?? .infinity
        var cues: [Captions.Cue] = []
        let named = call.has("clip") ? Set(try f.clips().map(\.id)) : nil
        /// Those in a group are seen like the others, at its place on the timeline.
        func said(_ c: Comp, _ named: Set<ID>?, _ deep: Int = 0) -> [(start: Double, end: Double, lane: Int, text: String)] {
            c.clips.filter(\.enabled).flatMap { k -> [(start: Double, end: Double, lane: Int, text: String)] in
                if k.kind == .text { return named?.contains(k.id) ?? (k.notes == Structure.note) ? [(k.start, k.end, k.lane, k.prop("text").value.text)] : [] }
                guard named?.contains(k.id) ?? true, k.kind == .comp, deep < 9, !c.lane(k.lane).hidden, !k.reversed, !k.hasTimeCurve, let i = p.comp(k.comp) else { return [] }
                return said(i, nil, deep + 1).map { (max(k.start, k.start + ($0.start - k.sourceIn) / k.speed), min(k.end, k.start + ($0.end - k.sourceIn) / k.speed), k.lane, $0.text) }.filter { $0.end > $0.start }
            }
        }
        for k in said(f.comp, named).filter({ $0.end > from && $0.start < to }).sorted(by: { ($0.start, -$0.lane) < ($1.start, -$1.lane) }) {
            let start = max(k.start, from) - from, text = k.text
            // Some designs show one caption with several texts.
            if let l = cues.last, abs(l.start - start) < 0.01 { if !l.text.contains(text) { cues[cues.count - 1].text += "\n" + text }; continue }
            cues.append(Captions.Cue(start: start, end: min(k.end, to) - from, text: text))
        }
        guard !cues.isEmpty else { throw CommandError("There are no captions \(from > 0 || to.isFinite ? "in this part" : "on the timeline"). add_captions puts them there.") }
        var url = try file(path ?? p.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-"), ending, call)
        let other = url.pathExtension.lowercased() != ending
        if other { url = url.deletingPathExtension().appendingPathExtension(ending) }
        let (place, over) = try free(url, named: path != nil, other: other, call)
        url = place.url
        func write() throws -> String? {
            try FileManager.default.createDirectory(at: place.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            url = try Captions(cues).write(to: place.url, over: over)
            return url == place.url ? nil : Exporter.taken(place.url, url)
        }
        if let d = call.draft { d.afterwards { do { return try write() } catch { return "“\(place.url.lastPathComponent)” was not written: \(Show.error(error))" } } } else if let w = try write() { call.warn(w) }
        return CommandResult("Wrote \(Read.count(cues.count, "caption")) to \(url.path).", project: p.id, data: ["file": .string(url.path), "captions": .num(cues.count)])
    }

    private static func report(_ j: Exports.Job, _ call: Call, _ project: ID?) -> CommandResult {
        if j.state == .done { j.problems.prefix(6).forEach(call.warn) }
        return CommandResult(ok: j.state != .failed, j.isOver ? j.text : j.text + ". Ask again: \(Show.call("export_status", ["export": .string(j.id), "wait": .number(((j.left ?? 20) / 5).rounded().clamped(4, 9) * 5)]))", project: project ?? j.project, data: j.json)
    }

    private static let bytes = #"\d[\d.]*\s*[kmg](i?b|ilobytes?|egabytes?|igabytes?)\b(?!\s*(/|per\b))"#

    /// "25 MB", "500 kB", "1 GB" in megabytes. nil when that isn't in it.
    static func megabytes(_ s: String) -> Double? {
        guard let r = s.range(of: bytes, options: [.regularExpression, .caseInsensitive]), let n = Double(s[r].prefix { $0.isNumber || $0 == "." }) else { return nil }
        return n * (["k": 0.001, "g": 1000][s[r].first(where: \.isLetter)?.lowercased() ?? ""] ?? 1)
    }

    /// "4k", "1080p", "50%", "1280x720"
    /// - Parameter again: The call with another size.
    static func size(_ s: String, _ c: Comp, _ p: Project? = nil, note: (String) -> Void = { _ in }, again: (String) -> String = { "\"size\": \"\($0)\"" }) throws -> (w: Int, h: Int) {
        // "720 px wide", "1920 * 1080", "1280:720"
        let t = s.replacingOccurrences(of: #"(?<=\d)\s*(px|pixels?|lines)\b"#, with: "", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: #"(?<=\d)\s*(\*|×|by)\s*(?=\d)|(?<=\d{3})\s*:\s*(?=\d{3})"#, with: "x", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let k = Easing.key(t), short = Double(min(c.width, c.height)), long = Double(max(c.width, c.height)), isTall = c.height > c.width
        func by(_ f: Double) -> (Int, Int) { (max(2, (Double(c.width) * f / 2).whole * 2), max(2, (Double(c.height) * f / 2).whole * 2)) }
        if ["original", "originalsize", "full", "fullsize", "same", "project", "auto", "default", "native", "source"].contains(k) { return by(1) }
        if ["4k", "uhd", "ultrahd", "2160p"].contains(k) { return by(3840 / long) }
        if ["8k"].contains(k) { return by(7680 / long) }
        if ["hd", "fhd", "fullhd"].contains(k) { return by(1080 / short) }
        if ["2k", "1440p", "qhd"].contains(k) { return by(1440 / short) }
        if k == "half" { return by(0.5) }
        // "640 wide" keeps the shape.
        func most(_ n: Double) throws { if n > 8192 { throw CommandError("“\(s)” is too large for a picture: 8192 pixels are the most.") } }
        for (word, full) in [("wide", c.width), ("high", c.height)] { if k.hasSuffix(word), let n = Double(k.dropLast(4)) { try most(n); if n >= 16 { return by(n / Double(full)) } } }
        if k.hasSuffix("p"), let n = Double(k.dropLast()), n >= 100, n <= 8192 || t.allSatisfy({ $0.isNumber || "pP".contains($0) }) { try most(n); return by(n / short) }
        /// Whether that is the shape the video has. nil when it says none.
        func isOwn(_ t: String) -> Bool? {
            guard let f = Format.size(t) else { return nil }
            return abs(Double(f.w) / Double(f.h) / (Double(c.width) / Double(c.height)) - 1) < 0.02 || c.width != c.height && (isTall ? ["portrait", "vertical"] : ["landscape", "horizontal", "wide", "widescreen"]).contains(Easing.key(t)) || c.height >= c.width && Format.isOpen(t)
        }
        // "1080p (Full HD)", "4K vertical": one word says how fine it is, the others say the shape or nothing about the picture.
        let fine = [#"\b\d{3,4}\s*p(?![a-z])"#, #"\b[248]\s*k\b"#, #"\b(ultra\s*|u|q)hd\b"#, #"\b(full\s*|f)?hd\b"#]
        let word = fine.lazy.compactMap { t.range(of: $0, options: [.regularExpression, .caseInsensitive]) }.first.map { String(t[$0]) }
        if let word, word.count < t.count, t.range(of: #"\d\s*[xX]\s*\d"#, options: .regularExpression) == nil {
            let rest = t.replacingOccurrences(of: fine.joined(separator: "|"), with: " ", options: [.regularExpression, .caseInsensitive]), own = isOwn(rest)
            if own == nil, rest.contains(where: { $0.isLetter || $0.isNumber }) { note("“\(s)” was read as \(word).") }
            if own ?? true { return try size(word, c, p) }
        }
        if let n = Read.numbers(.string(t)), let a = n.first {
            if ["", "px"].contains(a.unit) { for x in n.prefix(2) { try most(x.value) } }
            if n.count == 1, a.unit == "%" {
                guard a.value >= 5, a.value <= 400 else { throw CommandError("“size” can be 5% to 400% of the frame, not “\(s)”.") }
                return by(a.value / 100)
            }
            if n.count == 1, a.value >= 0.05, a.value <= (a.unit == "x" ? 4 : a.unit == "" ? 1 : 0) { return by(a.value) }
            // 1080 is said for 1080p, and 1920 for the longer side. (20 or 50 is none of them.)
            if n.count == 1, a.unit == "", a.value >= 100, a.value <= 8192 {
                let lines = [240, 360, 480, 540, 720, 1080, 1440, 2160].contains(a.value), isLong = [1280, 1920, 2560, 3840].contains(a.value), r = by(a.value / (lines ? short : isLong ? long : Double(c.width)))
                if r != by(1) { note("“\(s)” was read as \(a.value.whole)\(lines ? "p" : isLong && isTall ? " pixels high" : " pixels wide"), which is \(r.0)×\(r.1) here.") }
                return r
            }
            if n.count == 2, n.allSatisfy({ ["", "w", "h", "wide", "high"].contains($0.unit) }), a.value >= 16, n[1].value >= 16, a.value <= 8192, n[1].value <= 8192 { return (Int(a.value / 2) * 2, Int(n[1].value / 2) * 2) }
        }
        // "vertical (1080x1920)", "9:16": a shape, and only sometimes a size as well.
        if let f = Format.size(t) {
            guard isOwn(t) == true else {
                let same = word.map { " For \($0) in the shape it has: \(again($0))." } ?? ""
                throw CommandError("\(p.map { "“\($0.name)”" } ?? "The project") is \(c.width)×\(c.height), so its file can't be “\(s)”.\(same) \(same.isEmpty ? "Change" : "For the other shape change") the project first: \(Show.call("update_project", ["project": .str(p?.id), "format": .string("\(f.w)x\(f.h)")])). Then export it again.")
            }
            return s.range(of: #"\d{3}|\d\s*k\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? f : by(1)
        }
        throw CommandError("“size” can be 4k, 1080p, 720p, 50% or a size like 1280x720, not “\(s)”.")
    }

    /// How many seconds it may take. `true` means until it is done, not one second. (Many programs give up on a call after a minute.)
    private static func patience(_ call: Call) throws -> Double? {
        let most = max(50, call.engine.patience)
        switch call["wait"] {
        case .bool(let on)?: return on ? most : 0
        case .string(let s)? where ["true", "yes", "done", "until done"].contains(s.lowercased()): return most
        default: return try call.number("wait")
        }
    }

    static func status(_ call: Call) throws -> CommandResult {
        let x = call.engine.exports, all = x.all, wait = min(120, try patience(call) ?? 0)
        guard let id = try call.text("export") ?? all.last(where: { !$0.isOver })?.id ?? all.last?.id else { return CommandResult("Nothing has been exported since \(call.engine.host is FileHost ? "this program" : "the app") started.", data: ["exports": []]) }
        guard x[id] != nil else { throw CommandError("There is no export “\(id)”.\(all.isEmpty ? "" : " There are: \(all.suffix(8).map { "\($0.id) (\($0.state.rawValue))" }.joined(separator: ", ")).")") }
        guard let j = x.wait(id, wait, news: call.progress) else { throw CommandError("There is no export “\(id)”.") }
        // (As they are now: while this one was waited for they went on.)
        let others = call.has("export") ? [] : x.all.filter { $0.id != id }.suffix(5)
        var r = report(j, call, nil)
        r.ok = true
        if !others.isEmpty { r.message += "\n" + others.map(\.text).joined(separator: "\n") }
        return r
    }

    static func cancel(_ call: Call) throws -> CommandResult {
        let x = call.engine.exports, all = x.all, on = all.filter { !$0.isOver }
        // Who names its project or its file means that one: the export of another is never stopped for it.
        let more = call.takeRest { ["project", "projectid", "projectname", "name", "title"].contains(Easing.key($0)) || isPlace($0) }
        let said = try (call.text("export").map { [("export", $0)] } ?? []) + more.flatMap { n in (n.value.strings ?? [n.value.text ?? n.value.string()]).filter { !$0.isEmpty }.map { (n.name, $0) } }
        let fit = said.isEmpty ? Array(on.prefix(1)) : all.filter { j in said.allSatisfy { isMeant(j, $0, $1) } }
        // (An id says more than a name: two projects can be called the same.)
        let own = fit.filter { j in said.contains { $0.1 == j.id || $0.1 == j.project } }, hits = own.isEmpty ? fit : own, go = hits.filter { !$0.isOver }
        guard go.count == 1 else {
            if go.isEmpty, let last = hits.last { return CommandResult("Nothing to stop. \(last.text)", data: last.json) }
            guard !on.isEmpty else { throw CommandError("No export is running.") }
            let who = Read.list(said.map { "“\($0.1)”" })
            throw CommandError("Nothing was stopped: \(go.isEmpty ? "no export of \(who) is running" : "\(go.count) exports of \(who) are running"). \((go.isEmpty ? on : go).suffix(8).map { "To stop \($0.title) (\($0.url.lastPathComponent)): \(Show.call("cancel_export", ["export": .string($0.id)]))." }.joined(separator: " "))")
        }
        let j = x.cancel(go[0].id) ?? go[0]
        return CommandResult(j.isOver ? j.text : "Export \(j.id) is stopping.", project: j.project, data: j.json)
    }

    private static func isPlace(_ name: String) -> Bool { ["file", "filename", "filepath", "path", "output", "outputfile", "outputpath", "url"].contains(Easing.key(name)) }

    /// Whether an export is the one that is named: by its id, by its project or by its file.
    private static func isMeant(_ j: Exports.Job, _ name: String, _ w: String) -> Bool {
        let project = [j.project, j.title], file = [j.url.path, j.url.lastPathComponent, j.url.deletingPathExtension().lastPathComponent], w = (w as NSString).expandingTildeInPath
        return (Easing.key(name).hasPrefix("project") ? project : isPlace(name) ? file : [j.id] + project + file).contains { Op.alike($0, w) }
    }

    // MARK: Own effects

    static func create(_ call: Call) throws -> CommandResult {
        var o = call["definition"] ?? .null
        // Some send the parts of it side by side.
        let more = call.takeRest()
        if var d = o.object { for m in more where d[m.name] == nil { d[m.name] = m.value }; o = .object(d) }
        let (d, time, before) = try CustomEffects.save(o)
        let slow = time > 40 ? " It takes about \(Int(time)) ms for a picture in HD, so it won't play smoothly." : ""
        return CommandResult("“\(d.name)” works and is saved: use it as \"\(d.id)\".\(slow)\(before.map { " The one it takes the place of is kept: \($0.path)." } ?? "")\n\(Library.describe(d))", data: ["effect": .string(d.id)])
    }

    static func delete(_ call: Call) throws -> CommandResult {
        let name = try call.text("effect") ?? ""
        // (One's own first: it can be called like one of ours.)
        guard let d = EffectRegistry.shared.all.first(where: { CustomEffects.isMine($0.id) && Easing.key($0.id) == Easing.key(name) }) ?? EffectRegistry.shared.find(name) else { throw CommandError("There is no effect “\(name)”.") }
        guard CustomEffects.isMine(d.id) else { throw CommandError("“\(d.name)” is built in and can't be deleted. To take it off a clip use remove_effect.") }
        try CustomEffects.delete(d.id)
        return CommandResult("Deleted “\(d.name)”. Clips that use it go without it from the next start on.")
    }
}
