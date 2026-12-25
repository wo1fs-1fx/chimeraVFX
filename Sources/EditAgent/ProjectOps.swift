import EditCore
import EditRender
import Foundation

/// This program, for status and the clients that ask.
public enum About {
    /// From the app around it, or from the VERSION file while developing.
    public static let version: String = {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { return v }
        let folder = Places.executable.deletingLastPathComponent()
        if let i = NSDictionary(contentsOf: folder.appendingPathComponent("../Info.plist").standardizedFileURL), let v = i["CFBundleShortVersionString"] as? String { return v }
        let source = Places.resources.deletingLastPathComponent().appendingPathComponent("VERSION")
        return ((try? String(contentsOf: source, encoding: .utf8)) ?? "0.1").trimmingCharacters(in: .whitespacesAndNewlines)
    }()
}

/// Frame sizes by the names people use for them.
enum Format {
    static let names = ["landscape", "vertical", "square", "portrait", "4k"]

    static func size(_ s: String) -> (w: Int, h: Int)? {
        let k = Easing.key(s)
        switch k {
        case "landscape", "wide", "widescreen", "horizontal", "169", "hd", "fullhd", "1080p", "youtube", "tv", "film": return (1920, 1080)
        case "vertical", "916", "story", "stories", "reel", "reels", "tiktok", "shorts", "short", "phone", "mobile": return (1080, 1920)
        case "square", "11": return (1080, 1080)
        case "portrait", "45", "instagram", "feed", "post": return (1080, 1350)
        case "4k", "uhd", "2160p", "4klandscape": return (3840, 2160)
        case "4kvertical", "vertical4k": return (2160, 3840)
        case "720p": return (1280, 720)
        case "1440p", "2k", "qhd": return (2560, 1440)
        case "43", "classic", "vhs": return (1440, 1080)
        case "219", "cinema", "cinemascope", "ultrawide": return (2560, 1080)
        default:
            if let n = Read.numbers(.string(s)), n.count == 2, n[0].value >= 16, n[1].value >= 16 { return (n[0].value.whole, n[1].value.whole) }
            // "9x16", "3:2", "2.39:1": no frame has so few pixels, so that is its shape.
            let sides = s.lowercased().replacingOccurrences(of: "by", with: "x").split { "x×*:".contains($0) }.map { Double($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            if sides.count == 2, let a = sides.first, let b = sides.last, a >= 1, b >= 1, a < 100, b < 100, a != b || a == 1, a < b * 4, b < a * 4 {
                func even(_ v: Double) -> Int { (v / 2).whole * 2 }
                return size("\(a.whole)\(b.whole)") ?? (even(1080 * max(1, a / b)), even(1080 * max(1, b / a)))
            }
            // "vertical (1080x1920)": the size in it.
            if let r = s.range(of: #"\d{2,5}\s*[x×X*]\s*\d{2,5}"#, options: .regularExpression), r != s.startIndex..<s.endIndex { return size(String(s[r])) }
            // "Full HD portrait", "4K 9:16": one word says the shape, another how fine it is.
            let words = words(s)
            guard words.count > 1 else { return nil }
            let all = (isOpen(s) ? words : words.filter { !open.contains(Easing.key($0)) }).compactMap(size), wide = all.first { $0.w > $0.h }
            guard let tall = all.first(where: { $0.w <= $0.h }) else { return wide }
            let fine = Double(wide?.h ?? 1080) / 1080
            return ((Double(tall.w) * fine).whole, (Double(tall.h) * fine).whole)
        }
    }

    private static func words(_ s: String) -> [String] { s.split { !$0.isLetter && !$0.isNumber && $0 != ":" }.map(String.init) }
    private static let open: Set<String> = ["instagram", "feed", "post"], fine: Set<String> = ["hd", "fullhd", "1080p", "4k", "uhd", "2160p", "720p", "1440p", "2k", "qhd", "youtube", "tv", "film"]
    /// Instagram shows several shapes: its name only stands for one where no other word says which, unlike in "Instagram Reels" and "instagram square".
    static func isOpen(_ s: String) -> Bool {
        let list = words(s)
        return list.contains { open.contains(Easing.key($0)) } && !list.contains { w in !open.contains(Easing.key(w)) && !fine.contains(Easing.key(w)) && size(w) != nil }
    }

    /// "1080p60", "4K @ 30", "vertical, 60 fps": how many pictures a second, and the rest. (Without a word for it only what is usual: "1080p 16:9" and "1080p 10-bit" say nothing about that.)
    static func rate(_ s: String) -> (fps: Double, rest: String)? {
        let said = #"[\s@/,]*(\b(at|with|in)\s+)?(?<![\d.])\d{1,3}(\.\d+)?\s*(fps|hz|frames\s+(per|a)\s+second)\b"#, usual = #"((?<=\d[pk])[\s@/]*|\s*@\s*)(23\.9\d+|24|25|29\.97|30|48|50|59\.94|60|120)p?(?![\d.]*\s*[-:%×*\w])"#
        guard let r = s.range(of: "\(said)|\(usual)", options: [.regularExpression, .caseInsensitive]), let n = Double(s[r].filter { $0.isNumber || $0 == "." }) else { return nil }
        return (n, s.replacingCharacters(in: r, with: "").trimmingCharacters(in: .whitespaces))
    }

    /// The shape of a picture or video, in the size of Full HD, whatever its own: titles and effects need the pixels.
    private static func like(_ path: String, _ call: Call) throws -> (w: Int, h: Int)? {
        let plain = path.hasPrefix("file://") ? URL(string: path)?.path ?? path : path, file = (plain as NSString).expandingTildeInPath
        guard file.hasPrefix("/") else { return nil }
        guard FileManager.default.fileExists(atPath: file) else { throw CommandError("There is no file \(path) to take the format from.") }
        let i = try call.engine.tools.probe(file)
        guard i.width > 0, i.height > 0 else { throw CommandError("\(i.name) has no picture to take the format from.") }
        let w = Double(i.width), h = Double(i.height), k = min(1920 / max(w, h), 1080 / min(w, h))
        // Very long and narrow pictures stay a size that players can show.
        func side(_ v: Double) -> Int { max(64, Int((v * k / 2).rounded()) * 2) }
        return (side(w), side(h))
    }

    /// "resolution": {"width": 1080, "height": 1920}, "size": [1080, 1920], "settings": {"fps": 60, …}
    @Sendable static func boxed(_ given: inout [String: JSON], _ rest: inout [String: JSON]) {
        if let k = rest.keys.first(where: { ["settings", "options", "config", "format"].contains(Easing.key($0)) }), let o = rest[k].map(Call.unpacked)?.object, let op = Op.find("create_project") {
            rest[k] = nil
            for (n, v) in o { if let a = op.arg(n) { given[a.name] = given[a.name] ?? v } else { rest[n] = rest[n] ?? v } }
        }
        if let f = given["format"].map(Call.unpacked), f.array != nil || f.object != nil, let n = Read.numbers(f), n.count == 2 { given["format"] = .string("\(n[0].value.whole)x\(n[1].value.whole)") }
    }

    /// The frame from “format”, “width” and “height”. nil when none is given. ("60 fps" says nothing about it.)
    static func read(_ call: Call, old: (w: Int, h: Int)? = nil) throws -> (w: Int, h: Int)? {
        var out = old
        if let given = try call.text("format"), case let s = given.contains("/") ? given : rate(given)?.rest ?? given, !s.isEmpty || given.isEmpty {
            // (A path first: the folder of a video can be called “square” or “home-11”.)
            guard let f = try like(s, call) ?? size(s) ?? Read.numbers(.string(s)).flatMap({ $0.count == 2 ? ($0[0].value.whole, $0[1].value.whole) : nil }) else { throw CommandError("“format” can be \(Read.list(names, "or")), a size like 1920x1080, or the path of a picture or video to have its shape, not “\(s)”.") }
            out = f
        }
        let w = try call.number("width"), h = try call.number("height")
        if w == nil && h == nil, out == nil || !call.has("format") { return nil }
        let was = out ?? (1920, 1080)
        var r = (w: w?.whole ?? was.w, h: h?.whole ?? was.h)
        guard Comp.sides.contains(r.w), Comp.sides.contains(r.h) else { throw CommandError("The frame can be 16 to 8192 pixels wide and high, not \(r.w)×\(r.h).") }
        // Video files need even sizes.
        if r.w % 2 + r.h % 2 > 0 { r = (r.w + r.w % 2, r.h + r.h % 2); call.warn("Video needs an even width and height, so the frame is \(r.w)×\(r.h).") }
        return r
    }
}

extension Op {
    private static let format = Arg("format", .text, "landscape (1920×1080), vertical (1080×1920), square, portrait (4:5), 4k, a size like 1280x720, or a file's path to have its shape", aliases: ["size", "aspect", "aspect_ratio", "resolution", "ratio", "preset", "orientation"])
    private static let width = Arg("width", .integer, "Frame width in pixels, instead of a format"), height = Arg("height", .integer, "Frame height in pixels")

    static let batch = Op("batch", .projects, .none, "Runs several commands as one undo step. A later step can use what an earlier one made: \"$1.clip\", or \"$name.clip\" for a step with \"as\": \"name\"", [
        .need("ops", .list, "The commands in order, each like {\"op\": \"add_text\", \"text\": \"Hi\", \"as\": \"title\"}", aliases: ["commands", "steps", "operations", "list", "actions", "edits", "calls"]),
        Arg("project", .text, "Project for all steps that don't name one"),
        Arg("atomic", .flag, "true (default): when a step fails nothing is changed. false: the other steps are kept", aliases: ["all_or_nothing"]),
        Arg("label", .text, "What the undo menu calls it"),
    ], order: ["project"], example: ["project": "trip", "ops": [["op": "add_clip", "media": "beach.mov", "as": "beach"], ["op": "add_effect", "clip": "$beach.clip", "effect": "glow"]]]) { try $0.engine.batch($0) }

    static let projectOps: [Op] = [
        Op("status", .projects, .none, "What is open in the app, where things are, exports that are running", aliases: ["info", "ping", "version", "whoami"]) { call in
            let e = call.engine, all = try e.host.projects(), open = e.host.open
            var lines = ["chimeraEDIT \(About.version), \(Read.count(all.count, "project")) in \(Places.projects.path)."]
            if let o = open, let p = try? e.host.load(o.project) {
                lines.append("The app shows “\(p.name)” (\(p.id)) at \(Show.time(o.playhead)).\(o.selection.isEmpty ? "" : " Selected: \(o.selection.compactMap { p.comp(o.comp)?.clip($0)?.label }.joined(separator: ", ")).")")
            } else { lines.append(e.host is FileHost ? "The app is closed; commands work on the project files directly." : "The app is running with no project open.") }
            let r = EffectRegistry.shared.all, l = PresetRegistry.shared
            lines.append("Library: \(r.filter { $0.kind == .filter }.count) effects, \(r.filter { $0.kind == .generator }.count) generators, \(r.filter { $0.kind == .transition }.count) transitions, \(l.motions.count) motions, \(l.titles.count) titles, \(LookStore.shared.all.count) looks.")
            lines += e.exports.all.filter { !$0.isOver }.map(\.text)
            return CommandResult(lines.joined(separator: "\n"), data: ["version": .string(About.version), "folder": .string(Places.projects.path), "open": .str(open?.project), "projects": .num(all.count)])
        },
        Op("guide", .projects, .none, "How to make good videos with these commands. Read it first", [
            Arg("topic", .choice(Guide.topics.map(\.id)), "Leave it out for the start"),
        ], aliases: ["readme", "manual"], order: ["topic"], example: ["topic": "recipes"]) { call in
            let t = try call.choice("topic", Guide.topics.map(\.id), also: ["recipe": "recipes", "tips": "style", "command": "commands", "ops": "commands", "shader": "shaders", "examples": "recipes", "expression": "expressions"])
            return CommandResult(Guide.text(t))
        },
        Op("help", .projects, .none, "All commands, or everything about one", [
            Arg("command", .text, "A command, or a group like effects", aliases: ["name", "about", "topic", "cmd"]),
        ], aliases: ["ops", "commands", "list_commands", "list_ops"], order: ["command"], example: ["command": "add_text"]) { call in
            guard let s = try call.text("command") else { return CommandResult("Commands (help with \"command\" tells all about one):\n" + Op.overview()) }
            guard let t = Reference.help(s, line: false) else { throw CommandError(CommandEngine.unknown(s)) }
            return CommandResult(t)
        },
        Op("list_projects", .projects, .none, "All projects, the newest first", [Arg("query", .text, "Only those with this in the name", aliases: ["search", "name", "filter"])], aliases: ["projects", "ls", "list"], order: ["query"]) { call in
            let q = try call.text("query")?.trimmingCharacters(in: .whitespaces) ?? "", k = Easing.key(q), all = try call.engine.host.projects(), open = call.engine.host.open?.project
            // (A name can be nothing but signs.)
            let list = q.isEmpty ? all : all.filter { p in [p.name, p.id].contains { k.isEmpty ? $0.contains(q) : Easing.key($0).contains(k) } }
            var bad = call.engine.host.store.problems().map(\.text)
            if let u = Places.leftBehind { bad.append("There are more projects in \(u.path), from when this app was called \(OldName.app). They don't show here. To use one, drag its .json file onto the start screen of the app: that makes a copy here.") }
            guard !list.isEmpty else { return CommandResult(all.isEmpty ? try call.engine.listing() : "No project has “\(q)” in its name. \(try call.engine.listing())", data: ["projects": []], warnings: bad) }
            let lines = list.prefix(40).map { p in "\(p.id)\(alike(p.id, p.name) ? "" : " “\(p.name)”") \(p.width)×\(p.height) \(Show.time(p.duration)), \(Read.count(p.clips, "clip")), changed \(Show.ago(p.modified))\(p.id == open ? ", open in the app" : "")" }
            return CommandResult("\(Read.count(list.count, "project")):\n" + lines.joined(separator: "\n") + (list.count > 40 ? "\n… and \(list.count - 40) more; narrow it down with “query”" : ""),
                                 data: ["projects": .array(list.prefix(40).map { ["id": .string($0.id), "name": .string($0.name)] })], warnings: bad)
        },
        Op("create_project", .projects, .none, "Makes a project: a video with an empty timeline", [
            .need("name", .text, "What it is called", aliases: ["title", "project"]),
            format, width, height,
            Arg("fps", .number, "Frames per second: 24, 25, 30 (default), 50 or 60", aliases: ["frame_rate", "rate"]),
            Arg("background", .value, "Color behind everything; black without it", aliases: ["background_color", "bg", "color"]),
        ], aliases: ["new_project", "create", "new"], order: ["name"], example: ["name": "Trip to Rome", "format": "vertical"], reading: Format.boxed) { call in
            let name = try (call.text("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw CommandError("The project needs a “name”.") }
            let asked = try Format.read(call), rate = try fps(call), size = asked ?? (1920, 1080), said = (size: asked != nil, rate: rate != nil)
            var p = Project(id: "", name: String(name.prefix(120)), width: size.w, height: size.h, fps: rate ?? 30)
            if let b = call["background"] {
                guard let c = Read.color(b) else { throw CommandError("“background” is a color like navy or #101820, not \(Read.quoted(b)).") }
                p.mainComp.background = c
            }
            // Models like to repeat themselves: a project with this name that is empty, or that they made a moment ago, is the one they mean.
            // ("birthday_video" after "birthday-video" is the other name they were told to use.)
            let same = try call.engine.host.projects().filter { alike($0.name, name) } + (call.draft?.new ?? []).filter { alike($0.name, name) }.map { ProjectInfo($0) }
            let filled = same.filter { $0.clips > 0 }
            if let e = same.first(where: { $0.clips == 0 }), let old = try? call.engine.host.load(e.id) { return try again(old, p, call, said, beside: filled) }
            if call.draft == nil {
                let mine = filled.filter { o in [o.name, o.id].contains { $0.lowercased() == name.lowercased() } && isTheirs(o.id, call) }.compactMap { try? call.engine.host.load($0.id) }
                if let old = mine.first(where: { !call.engine.insists(call.who, on: $0) }) { return try again(old, p, call, said, beside: filled) }
            }
            // Somebody who sits in front of it means the one on the screen, most of the time, and would look for the changes there in vain.
            if call.draft == nil, let o = same.first(where: { $0.id == call.engine.host.open?.project }) {
                var change: [String: JSON] = [:]
                if (o.width, o.height) != (size.w, size.h), (size.w, size.h) != (1920, 1080) { change["format"] = .string("\(size.w)x\(size.h)") }
                if let rate, rate != 30, (try? call.engine.host.load(o.id))?.mainComp.fps != p.mainComp.fps { change["fps"] = .number(p.mainComp.fps) }
                throw CommandError("“\(o.name)” is open in the app, so nothing new was made. It is project \(o.id), \(o.width)×\(o.height), \(Show.time(o.duration)) long, with \(Read.count(o.clips, "clip")). To change that one: \(change.isEmpty ? "go on with \"project\": \"\(o.id)\"" : Show.call("update_project", .object(change.merging(["project": .string(o.id)]) { $1 }))). For a new video use another name: \(call.again(["name": .string("\(name) 2")])).")
            }
            kept(filled, call)
            let store = call.engine.host.store
            for _ in 0..<50 {
                p.id = store.freeID(name)
                var n = 2
                while call.draft?.has(p.id) == true { p.id = store.freeID("\(name) \(n)"); n += 1 }
                if let d = call.draft { d.add(p); break }
                do { try call.engine.host.create(p, who: call.who); break } catch is ProjectExists { continue }
            }
            call.didChange = true
            return CommandResult(call.draft == nil ? made(p, p.mainComp, beside: filled) : "Created “\(p.name)” (project \(p.id)): \(Show.frame(p.mainComp)).", project: p.id, data: frame(p.id, p.mainComp))
        },
        Op("read_project", .projects, .reads, "The timeline as text: lanes from top to bottom with clips, effects, animation, media and problems", [
            Arg("comp", .text, "Only this composition", aliases: ["composition"]),
            Arg("detail", .choice(["normal", "full"]), "full adds every setting, keyframe and file path", aliases: ["format", "level", "verbose"]),
            Arg("from", .time, "Only clips after this time"), Arg("to", .time, "Only clips before this time"),
        ], aliases: ["show_project", "get_project", "outline", "timeline", "read", "read_timeline", "get_timeline"], example: ["project": "trip"]) { call in
            let p = try call.project(), f = try call.finder(p).here()
            let full = try call.choice("detail", ["normal", "full"], also: ["true": "full", "high": "full", "all": "full", "brief": "normal", "false": "normal", "json": "full", "outline": "normal"]) == "full"
            // (Times before the start count from the end, as they do for trim.)
            func at(_ name: String) throws -> Double? { try call[name].map { try f.time($0, name) }.map { $0 < 0 ? max(0, f.comp.duration + $0) : $0 } }
            let o = Summary(full: full, from: try at("from"), to: try at("to"), limit: full ? 40 : 60)
            let bad = Check.structure(p).filter { $0.level == .problem }.prefix(6).map(\.line)
            var text = o.text(p, comp: call.has("comp") ? f.comp.id : nil)
            if let s = f.open { text += "\nopen in the app at \(Show.time(s.playhead))\(s.selection.isEmpty ? "" : ", selected: \(s.selection.joined(separator: ", "))")" }
            if !p.log.isEmpty, full { text += "\nlast changes: " + p.log.suffix(5).map { "\($0.who): \($0.what)" }.joined(separator: "; ") }
            if let n = Show.next(p) { text += "\n\(n)" }
            let used = Set(p.comps.flatMap(\.clips).compactMap(\.media)), missing = p.media.filter { used.contains($0.id) && Places.file($0, project: p.id) == nil }
            return CommandResult(text, project: p.id, data: ["missing": .list(missing.map(\.name)), "next": .str(Show.next(p, idle: true)), "lacks": .array(Contents.lacks(p).map { ["what": .string($0.what), "call": .string($0.call)] }), "duration": .number(f.comp.duration.tidy), "clips": .num(f.comp.clips.count), "authors": .list(p.log.filter { !$0.what.hasPrefix(Media.looked) }.suffix(30).map(\.who)), "modified": .number(p.modified.timeIntervalSince1970), "width": .num(f.comp.width), "height": .num(f.comp.height), "fps": .number(f.comp.fps)], warnings: Array(bad))
        },
        Op("update_project", .projects, .changes, "Changes a project: frame size, name, frame rate, background…", [
            Arg("name", .text, "A new name", aliases: ["title", "rename"]), Arg("format", .text, "vertical, landscape, square, or a size like 1080x1920", aliases: format.aliases), width, height,
            Arg("fps", .number, "Frames per second", aliases: ["frame_rate"]),
            Arg("background", .value, "Color behind everything", aliases: ["background_color", "bg", "color"]),
            Arg("range", .text, "Part to export, like \"2-10\"; \"all\" for everything", aliases: ["export_range", "in_out"]),
            Arg("notes", .text, "What the video is about, for you and others who work on it", aliases: ["description", "brief"]),
            Arg("magnetic", .flag, "true (default): the main lane closes its gaps by itself"),
            Arg("shutter", .number, "Shutter angle of motion blur in degrees; 180 looks like film"),
        ], aliases: ["set_project", "project_settings", "edit_project"], example: ["format": "vertical"]) { call in
            if let d = try forClips(call) { throw d }
            let changes: [String] = try call.edit { p in
                var said: [String] = []
                let f = try call.finder(p)
                if let n = try call.text("name")?.trimmingCharacters(in: .whitespaces), !n.isEmpty, n != p.name {
                    said.append("name “\(p.name)” → “\(n)” (the id stays \(p.id))"); p.name = String(n.prefix(120))
                    if let o = try call.engine.host.projects().first(where: { $0.id != p.id && alike($0.name, n) }) { call.warn("Another project is called “\(o.name)” as well: \(o.id). For this one say its id, \(p.id).") }
                }
                if let n = try call.text("notes"), n != p.notes ?? "" { p.notes = n.isEmpty ? nil : n; said.append("notes") }
                let old = p.mainComp.size, before = p
                if let s = try Format.read(call, old: (p.mainComp.width, p.mainComp.height)), s != (p.mainComp.width, p.mainComp.height) {
                    Reframe.change(p.main, s.w, s.h, in: &p)
                    Titles.settle(from: before, p.main, call, in: &p)
                    said.append("frame \(Int(old.x))×\(Int(old.y)) → \(s.w)×\(s.h)")
                    // (A small picture in the picture never filled it, and what is locked stays as it is.)
                    let filled = Set(before.mainComp.clips.filter { k in Sizing.box(k, before, before.mainComp, at: k.start + k.duration / 2).map { $0.max.x - $0.min.x > old.x - 2 && $0.max.y - $0.min.y > old.y - 2 } ?? false && !before.mainComp.isLocked(k) }.map(\.id)), id = p.id
                    func unfilled(_ p: Project) -> String? {
                        let bars = p.mainComp.clips.filter { k in filled.contains(k.id) && p.item(k.media).map { m in m.width > 0 && k.fit == .fit && !k.blursBars && Swift.abs(Double(m.width) / Double(m.height) - old.x / old.y) < 0.05 } ?? false }
                        guard !bars.isEmpty, Swift.abs(old.x / old.y - p.mainComp.size.x / p.mainComp.size.y) > 0.05 else { return nil }
                        var fit: [String: JSON] = ["project": .string(p.id), "style": "crop"]
                        // Without “clip” it is all of the main lane.
                        if Set(bars.map(\.id)) != Set(Timeline.lane(0, of: p.mainComp).filter { [.video, .image, .comp].contains($0.kind) }.map(\.id)) { fit["clip"] = .string(bars.map(\.id).joined(separator: ", ")) }
                        return "\(Read.count(bars.count, "clip")) no longer fill\(bars.count == 1 ? "s" : "") the frame. Next: \(Show.call("fit_media", .object(fit))) crops \(bars.count == 1 ? "it, so that it does" : "them, so that they do"). Without “style” a blurred copy goes behind."
                    }
                    // In a batch a later step often takes care of them, or of some of them.
                    if let d = call.draft { d.afterwards { [unowned d, host = call.engine.host] in (try? d.project(id, host)).flatMap(unfilled) } } else if let s = unfilled(p) { call.warn(s) }
                }
                var c = p.mainComp
                if let r = try fps(call), Swift.abs(r - c.fps) > 1e-6 {
                    said.append("\(c.rate.name) → \(FrameRate(r).name) fps")
                    c.setRate(r)
                }
                if let b = call["background"] {
                    guard let x = Read.color(b) else { throw CommandError("“background” is a color like navy or #101820, not \(Read.quoted(b)).") }
                    if x != c.background { said.append("background \(c.background.hex) → \(x.hex)"); c.background = x }
                }
                if let m = try call.flag("magnetic"), m != c.magnetic { c.magnetic = m; Timeline.pack(&c); said.append("magnetic main lane \(m ? "on" : "off")") }
                if let s = try call.number("shutter")?.clamped(0, 720), s != c.shutter { c.shutter = s; said.append("shutter \(c.shutter.short)°") }
                if let r = try call.text("range") {
                    if ["all", "none", "off", "everything", ""].contains(r.lowercased()) { if c.rangeIn != nil || c.rangeOut != nil { c.rangeIn = nil; c.rangeOut = nil; said.append("range: everything") } } else if case let (a, b) = try range(r, f.here()), a != c.rangeIn || b != c.rangeOut {
                        c.rangeIn = a; c.rangeOut = b
                        said.append("range \(Show.span(a, b))")
                        if !c.clips.isEmpty, a > c.duration - c.frame { call.warn("The video ends at \(Show.time(c.duration)), so there is nothing in that part yet.") }
                    }
                }
                p.mainComp = c
                return (said, said.isEmpty ? "Project settings" : "Change " + said.map { String($0.prefix { $0 != " " }) }.joined(separator: ", "))
            }
            // "It is like that already" was read as "at half speed already".
            if changes.isEmpty {
                let odd: [String] = call.takeRest().map { "“" + $0.name + "”" }, given = call.asked.values.filter { $0 != .null && $0.text?.trimmingCharacters(in: .whitespaces) != "" }
                if !odd.isEmpty { throw CommandError("Nothing was changed: a project has no \(Read.list(odd, "or")). What clips have is changed with set.") }
                if given.isEmpty { throw CommandError("Say what to change: “name”, “format” (the size of the frame), “fps”, “background”, “range” (the part to export) or “notes”. What clips have is changed with set.") }
                return CommandResult("Nothing to change: it is like that already.")
            }
            // (Switched on, it closes its gaps at once.)
            if changes.contains(where: { $0.hasPrefix("magnetic") }) { Edits.tellMoved(call.base?.mainComp, call.edited?.mainComp, call) }
            return CommandResult("Changed \(changes.joined(separator: "; ")).")
        },
        Op("duplicate_project", .projects, .changes, "Copies a project, to try something without touching the original", [Arg("name", .text, "Name of the copy", aliases: ["title", "new_name"])], aliases: ["copy_project"], order: ["name"], example: ["name": "Trip, short version"]) { call in
            if call.draft != nil { throw CommandError("duplicate_project can't be part of a batch. Send it on its own.") }
            var p = try call.project()
            let from = p.id, name = try call.text("name") ?? p.name + " copy", store = call.engine.host.store
            p.name = name
            p.created = Date()
            p.modified = p.created
            p.log = []
            store.ownFiles(&p)
            repeat { p.id = store.freeID(name) } while !(try create(p, call))
            try store.copyFiles(from: from, to: p.id)
            call.didChange = true
            return CommandResult("Copied to “\(p.name)” (project \(p.id)).", project: p.id, data: ["project": .string(p.id)])
        },
        Op("delete_project", .projects, .changes, "Moves a project to the Trash. Media files stay where they are", aliases: ["remove_project"]) { call in
            let id = try call.projectID(), jobs = call.engine.exports.all.filter { $0.project == id && !$0.isOver }
            // (Without its files the rest of it would be black.)
            if let last = jobs.last { throw CommandError("\(last.title) is being exported and needs its files until that is done. To wait for it: \(Show.call("export_status", ["export": .string(last.id), "wait": 40])). To stop it: \(Read.list(jobs.map { Show.call("cancel_export", ["export": .string($0.id)]) })). Then delete it.") }
            let r = try call.engine.host.remove(id, who: call.who)
            call.didChange = true
            return CommandResult("Moved “\(r.name)” to \(r.place). To get it back, move its files (\(r.id).json and what else begins with \(r.id).) to \(call.engine.host.store.folder.path).", project: r.id)
        },
        Op("save", .projects, .reads, "Not needed: every change is saved at once and can be undone", aliases: ["save_project", "save_changes", "commit"], example: ["project": "trip"]) { call in
            let p = try call.project()
            return CommandResult("“\(p.name)” is saved: every change is, at once.", project: p.id)
        },
        Op("undo", .projects, .changes, "Takes back the last change (or several)", [Arg("steps", .integer, "How many; 1 without it", aliases: ["count", "times", "n"])], order: ["steps"]) { try undo($0, redo: false) },
        Op("redo", .projects, .changes, "Brings back what was undone", [Arg("steps", .integer, "How many; 1 without it", aliases: ["count", "times", "n"])], order: ["steps"]) { try undo($0, redo: true) },
        Op("versions", .projects, .changes, "How the project was earlier, further back than undo reaches, and going back there", [
            Arg("restore", .integer, "The number of the version to go back to; undo takes that back. Without it they are listed", aliases: ["number", "version", "to", "go_back_to"]),
        ], aliases: ["history", "list_versions", "restore_version", "backups"], order: ["restore"], example: ["project": "trip"]) { try versions($0) },
        Op("show", .projects, .reads, "Brings a project, a moment or clips to the screen in the app, for the person watching", [
            Arg("time", .time, "Moves the playhead there", aliases: ["at", "playhead"]), Arg("clip", .clips, "Selects these clips", aliases: ["clips", "select", "selection", "ids"]), Arg("comp", .text, "Opens this composition", aliases: ["composition"]),
        ], aliases: ["open", "open_project", "select", "seek", "goto"], example: ["project": "trip", "time": 3.5]) { call in
            let p = try call.project(), f = try call.finder(p)
            let clips = call.has("clip") ? try f.clips() : nil, t = try f.moment("time") ?? clips?.map(\.start).min()
            let go = { try call.engine.host.show(project: p.id, comp: f.comp.id, time: t, select: clips?.map(\.id)) }
            if let d = call.draft { d.afterwards("“\(p.name)” was not brought to the screen", go) } else { try go() }
            return CommandResult("“\(p.name)” is on screen\(t.map { " at \(Show.time($0))" } ?? "")\(clips.map { ", \(Finder.some($0)) selected" } ?? "").")
        },
        batch,
    ]

    /// "Slow the video in this project down": a speed, a fit, a look or an effect for the project is meant for what is on its main lane.
    private static func forClips(_ call: Call) throws -> Detour? {
        let own = call.takeRest { ["speed", "fit", "look", "effect"].contains(Easing.key($0)) }
        guard !own.isEmpty, let one = Op.find("set") else { return nil }
        let p = try call.project(), row = Timeline.lane(0, of: try call.finder(p).comp).filter { $0.kind.isVisual && !Timeline.isGap($0) }
        guard !row.isEmpty else { throw CommandError("“\(own[0].name)” is for clips, and there is no clip on the main lane yet.") }
        var set: [String: JSON] = ["clip": .string(row.map(\.id).joined(separator: ", "))], first = call.asked
        for o in own { set[o.name] = o.value }
        let note = "A project has no “\(own[0].name)”, so it went to \(Finder.some(row)), with set."
        guard !first.isEmpty else { return Detour(op: one, args: set.merging(["project": .string(p.id)]) { $1 }, note: note) }
        first["op"] = "update_project"; set["op"] = "set"
        // (The clips first: those that fill any frame need no word about bars.)
        return Detour(op: batch, args: ["project": .string(p.id), "ops": [.object(set), .object(first)]], note: note)
    }

    /// Whether two names stand for one project: "birthday_video" and "Birthday Video" do, “C” and “C++” don't, nor do two that are only signs.
    static func alike(_ a: String, _ b: String) -> Bool {
        let k = Easing.key(a)
        return k.isEmpty ? a.lowercased() == b.lowercased() : k == Easing.key(b) && a.filter("+#".contains) == b.filter("+#".contains)
    }

    /// It was made in the last hours by who is asking now.
    private static func isTheirs(_ id: ID, _ call: Call) -> Bool {
        guard let p = try? call.engine.host.load(id), let first = p.log.first else { return false }
        return first.who == CommandEngine.author(call.who) && Date().timeIntervalSince(p.created) < 6 * 3600
    }

    /// A project that is asked for once more: it is given back, an empty one with the frame that is wanted now.
    /// - Parameter said: whether the call names a size and a rate. (“format” can have both in it, or only one.)
    private static func again(_ old: Project, _ new: Project, _ call: Call, _ said: (size: Bool, rate: Bool), beside filled: [ProjectInfo]) throws -> CommandResult {
        let a = old.mainComp
        var b = new.mainComp
        // Only what was named: one that somebody had set up lost its shape, its frame rate and its color to a call with nothing but its name.
        if a.clips.isEmpty {
            if !said.size { (b.width, b.height) = (a.width, a.height) }
            if !said.rate { b.setRate(a.fps) }
            if !call.has("background") { b.background = a.background }
        }
        var data = frame(old.id, a.clips.isEmpty ? b : a).object ?? [:]
        guard a.clips.isEmpty else {
            // (30 is what many write without being asked.)
            let size = said.size && a.size != b.size, change = Show.call("update_project", ["project": .string(old.id), "format": .string("\(b.width)x\(b.height)")]), rate = said.rate && b.fps != a.fps && b.fps != 30, color = b.background == a.background ? nil : call["background"]
            // "Make it vertical" began like this, and as a note it was passed over. (1920×1080 is what many write without being asked.)
            if size, (b.width, b.height) != (1920, 1080) {
                let all: [String: JSON?] = ["project": .string(old.id), "format": .string("\(b.width)x\(b.height)"), "fps": rate ? .number(b.fps) : nil, "background": color]
                func with(_ c: Comp, _ ground: String) -> String { let l = [rate ? "\(c.rate.name) fps" : nil, color == nil ? nil : "the background \(ground)"].compactMap { $0 }; return "\(c.width)×\(c.height)\(l.isEmpty ? "" : " with \(Read.list(l))")" }
                throw CommandError("The project “\(old.name)” is there already, so nothing new was made. It is \(with(a, a.background.hex)). To make it \(with(b, color?.text ?? b.background.hex)): \(Show.call("update_project", .object(all.compactMapValues { $0 }))). For another project use another name.")
            }
            if size { call.warn("It is \(a.width)×\(a.height), not \(b.width)×\(b.height). To change that: \(change).") }
            if rate { call.warn("It has \(a.rate.name) fps, not \(b.rate.name). To change that: \(Show.call("update_project", ["project": .string(old.id), "fps": .number(b.fps)])).") }
            if let g = color { call.warn("It has the background \(a.background.hex), not \(g.text ?? b.background.hex). To change that: \(Show.call("update_project", ["project": .string(old.id), "background": g])).") }
            call.engine.tell(call.who, of: old)
            // (Small models that begin all over again would import and add everything once more.)
            let clips = Finder.some(a.clips.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }, 8), one = a.clips.count == 1
            return CommandResult("The project “\(old.name)” is there: you made it \(Show.ago(old.created)), so nothing new was made. It is project \(old.id), \(Show.frame(a)), \(Show.time(a.duration)) long. On its timeline \(one ? "is" : "are") \(clips) already, so don't add \(one ? "that" : "them") again: go on with what is to be done, by \(one ? "this id" : "these ids"). For another project use another name.", project: old.id, data: .object(data))
        }
        if (a.width, a.height, a.fps, a.background) != (b.width, b.height, b.fps, b.background) {
            func change(_ p: inout Project) -> (Void, String) {
                Reframe.change(p.main, b.width, b.height, in: &p)
                p.mainComp.setRate(b.fps)
                p.mainComp.background = b.background
                return ((), "Project settings")
            }
            // (Its id is the only thing it needs to be found.)
            if let d = call.draft { try d.edit(old.id, call.engine.host, change) } else { try call.engine.host.edit(old.id, who: call.who, change) }
            data["changed"] = true
            call.didChange = true
            // (After this redo has nothing any more. What was taken back before is still among the versions.)
            if call.draft == nil, let v = call.engine.host.store.versions(old.id).first(where: { $0.head.clips > 0 }) { data["version"] = .num(v.number) }
            let was = [a.size == b.size ? nil : "\(a.width)×\(a.height)", a.fps == b.fps ? nil : "\(a.rate.name) fps", a.background == b.background ? nil : "the background \(a.background.hex)"].compactMap { $0 }
            call.warn("It had \(Read.list(was)) before; undo brings that back.")
        }
        kept(filled, call)
        return CommandResult(made(old, b, beside: filled), project: old.id, data: .object(data))
    }

    /// (Of six wordings this one led a small model on most often: to its files, and not to one more project.)
    private static func kept(_ before: [ProjectInfo], _ call: Call) {
        if before.count == 1 { call.warn("The one from before is kept as \(before[0].id), with \(Read.count(before[0].clips, "clip")).") }
        if before.count > 1 { call.warn("Those from before are kept as \(Read.list(before.map(\.id))).") }
    }

    /// Asked twice, it says the same: who reads that a project was there already wants a fresh one, and asks for ever.
    private static func made(_ p: Project, _ c: Comp, beside filled: [ProjectInfo]) -> String {
        "Done. \(filled.isEmpty ? "The" : "A new") project “\(p.name)” is created: \(Show.frame(c)), \(p.media.isEmpty ? "empty" : "with \(Read.count(p.media.count, "file")) and nothing on the timeline yet"). Its id is \(p.id), for “project” in every call from now on. \(stock(p))\(Show.next(p) ?? "")"
    }

    /// The files that are in it, by name. With only their number the next call was an import of five paths that were made up.
    private static func stock(_ p: Project) -> String {
        let m = p.media.prefix(8).map(\.label), more = p.media.count - m.count
        return m.isEmpty ? "" : "\(m.count == 1 && more == 0 ? "Its file needs" : "Its files need") no import: \(more > 0 ? m.joined(separator: ", ") + " and \(more) more" : Read.list(m)). "
    }

    private static func frame(_ id: ID, _ c: Comp) -> JSON { ["project": .string(id), "width": .num(c.width), "height": .num(c.height), "fps": .number(c.fps)] }

    private static func create(_ p: Project, _ call: Call) throws -> Bool {
        do { try call.engine.host.create(p, who: call.who); return true } catch is ProjectExists { return false }
    }

    private static func fps(_ call: Call) throws -> Double? {
        let given = try call.text("format"), said = given.flatMap { $0.contains("/") ? nil : Format.rate($0)?.fps }
        guard let f = try call.number("fps") ?? said else { return nil }
        if let said, said != f { call.warn("“fps” is \(f.short), so the \(said.short) in “\(given ?? "")” was left out.") }
        guard f >= 1, f <= 240 else { throw CommandError("“fps” can be 1 to 240 frames per second, not \(f.short).") }
        return FrameRate(f).value
    }

    /// "2-10", "0:02 to 0:10", "2,10"
    static func range(_ s: String, _ f: Finder) throws -> (Double, Double) {
        var why: (any Error)?
        for w in [" to ", "..", "–", "—", "-", ","] {
            let p = s.components(separatedBy: w).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard p.count == 2 else { continue }
            let r = Result { (try f.time(.string(p[0]), "range"), try f.time(.string(p[1]), "range")) }
            // ("start of c4, end of c4": c4 is seen twice.)
            if case .failure(let e) = r, why == nil, p.contains(where: { $0.range(of: #"^(start|beginning|middle|end) of "#, options: [.regularExpression, .caseInsensitive]) != nil }) { why = e }
            if case .success(let (a, b)) = r {
                guard b > a, a >= 0 else { throw CommandError("“range” has to end after it starts: \(Show.span(a, b)) doesn't.") }
                return (a, b)
            }
        }
        throw why ?? CommandError("“range” is two times, like \"2-10\" or \"0:02 to end\", not “\(s)”.")
    }

    private static func undo(_ call: Call, redo: Bool) throws -> CommandResult {
        let id = try call.projectID(), n = try call.integer("steps", 1...30) ?? 1, before = try? call.project()
        var said: [String] = []
        do { while said.count < n, let what = try call.engine.host.undo(id, redo: redo, who: call.who) { if !what.hasPrefix(Media.looked) { said.append(what) } } } catch {
            if said.isEmpty { throw error }
            call.warn("\(error)")
        }
        if said.isEmpty { return CommandResult(ok: false, redo ? "There is nothing to bring back." : "There is nothing to undo.") }
        call.didChange = true
        let p = try call.project(), c = p.mainComp, had = before?.mainComp.clips.count ?? 0
        // (A file that came with a clip goes with it, and is asked for by its old id.)
        let gone = (before?.media ?? []).filter { m in p.item(m.id) == nil }, more = gone.count > 4 ? ["\(gone.count - 4) more"] : []
        let files = gone.prefix(4).map { Places.file($0, project: id)?.path ?? $0.path }.joined(separator: ", ")
        let lost = gone.isEmpty ? "" : " \(Read.list(gone.prefix(4).map(\.label) + more)) \(gone.count == 1 ? "is no longer in the project; its file is" : "are no longer in the project; their files are") \(files)\(more.isEmpty ? "." : "…")"
        return CommandResult("\(redo ? "Brought back" : "Undid"): \(said.prefix(8).joined(separator: "; "))\(said.count > 8 ? " and \(said.count - 8) more" : "").\(said.count < n ? " There was no more." : "") The timeline has \(Read.count(c.clips.count, "clip")) and is \(Show.time(c.duration)) long.\(lost)\(redo || said.count == 1 && (!c.clips.isEmpty || had == 0) ? "" : " To bring \(said.count == 1 ? "it" : "all of that") back: \(Show.call("redo", ["project": .string(id), "steps": .num(said.count)]))")", data: ["steps": .num(said.count), "had": .num(had)])
    }

    private static func versions(_ call: Call) throws -> CommandResult {
        let id = try call.projectID(), store = call.engine.host.store, all = store.versions(id), now = try? call.engine.host.load(id)
        func isNow(_ v: Version) -> Bool { now.map { n in (try? store.version(v, of: id)).map { var p = n; p.goBack(to: $0); return p.same(as: n) } ?? false } ?? false }
        guard let n = try call.integer("restore", 0...1_000_000) else {
            if all.isEmpty { return CommandResult("There are no earlier versions of this project yet. They are kept by themselves while it is changed.", project: id) }
            let lines = all.prefix(40).map { v in "\(v.number): \(Show.ago(v.head.at)), \(Read.count(v.head.clips, "clip")), \(Show.time(v.head.duration))\(v.head.what.isEmpty ? "" : ", after “\(v.head.what)”")\(v.head.who.isEmpty ? "" : " by \(v.head.who)")" }
            // (The newest one is mostly what is there now.)
            let other = all.first { !isNow($0) }
            return CommandResult("Earlier versions of \(id), the newest first:\n" + lines.joined(separator: "\n") + "\n\(other.map { "\($0.number == all[0].number ? "" : "\(all[0].number) is how it is now. ")To go back to one: {\"op\": \"versions\", \"project\": \"\(id)\", \"restore\": \($0.number)}. That can be undone." } ?? "All of them are how it is now, so there is nothing to go back to.")", project: id,
                                 data: ["versions": .array(all.prefix(40).map { ["number": .num($0.number), "at": .string(ISO.string($0.head.at)), "clips": .num($0.head.clips), "duration": .number($0.head.duration.tidy)] })])
        }
        guard let v = all.first(where: { $0.number == n }) else { throw CommandError("There is no version \(n). versions without “restore” lists them.") }
        let old = try store.version(v, of: id)
        if isNow(v) { return CommandResult("Nothing was changed: the project is like version \(n) now.", project: id) }
        // A damaged file has to be one again before it can be changed.
        if store.problems().contains(where: { $0.id == id }) { try store.repair(id) }
        let c = try call.edit { p in p.goBack(to: old); return (p.mainComp, "Go back to how it was \(Show.ago(v.head.at))") }
        return CommandResult("The project is as it was \(Show.ago(v.head.at)): \(Read.count(c.clips.count, "clip")), \(Show.time(c.duration)). undo takes this back.", project: id)
    }
}

public extension Project {
    /// Becomes an earlier version of itself. Its name and the list of who did what stay.
    mutating func goBack(to old: Project) {
        var p = old
        p.id = id; p.name = name; p.log = log
        p.counter = max(counter, old.counter)
        self = p
    }
}
