import CoreGraphics
import EditCore
import EditRender
import Foundation

extension Arg {
    static let media = Arg.need("media", .media, "Media id, name or full path of a file", aliases: ["file", "path", "source", "src", "item", "id", "media_id", "asset", "filename"])
    /// For looking: where there is only one, it needs no name.
    static func media(orElse what: String) -> Arg { Arg("media", .media, "\(media.help). \(what)", aliases: media.aliases) }
}

extension Op {
    static let mediaOps: [Op] = [
        Op("import_media", .media, .changes, "Brings videos, pictures, sound or whole folders into a project, and says what is in them. add_clip puts them on the timeline", [
            .need("files", .files, "Full paths of files or folders", aliases: ["file", "path", "paths", "media", "folder", "folders", "source", "sources"]),
            Arg("describe", .flag, "true (default): also looks at the pictures and says what they show"),
            Arg("convert", .flag, "true: also makes copies of files macOS can't open (WebM, MKV…) that work. It can take minutes", aliases: ["transcode"]),
        ], aliases: ["import", "add_media", "import_files", "import_file", "load_media"], order: ["files"], example: ["files": ["<path of a video, a picture or a song>", "<path of a folder>"]], run: Media.importFiles),
        Op("list_media", .media, .reads, "The media of a project with sizes, lengths and what they show", [
            Arg("query", .text, "Only those with this in their name or in what they show, or a kind: video, image, audio", aliases: ["search", "filter", "kind", "type"]),
        ], aliases: ["get_media", "media", "media_pool"], order: ["query"], run: Media.list),
        Op("look_at_media", .media, .reads, "A picture of a media file: moments of a video side by side, or a single one; of several files (\"all\") a row each. Look before you cut", [
            .media(orElse: "All of them without it"),
            Arg("time", .time, "One moment of a video, in its own seconds", aliases: ["at", "second"]),
            Arg("count", .integer, "How many moments side by side; 12 without it", aliases: ["frames", "n"]),
        ], aliases: ["view_media", "preview_media", "inspect_media", "see_media"], order: ["media", "time"], example: ["media": "beach.mov"], run: Media.look),
        Op("analyze_media", .media, .changes, "Finds the beats of music, the shots and best moments of a video, pauses, speech and what is said", [
            .media(orElse: "Not needed when there is only one song"),
            Arg("find", .text, "beats, energy (calm and loud parts), scenes (cuts), content (what shots show, best moments), silence, sounds (speech, music…), words (what is said) or all; what fits the file without it", aliases: ["what", "type", "analysis", "kind"]),
            Arg("language", .text, "Of the words, like \"en-US\" or \"de\"; that of the Mac without it", aliases: ["lang", "locale"]),
            Arg("markers", .flag, "Puts the beats on the timeline as markers, where the file plays", aliases: ["add_markers", "beat_markers"]),
            Arg("bpm", .number, "About how fast the music is, if twice or half as many beats were found", aliases: ["tempo"]),
        ], aliases: ["analyse_media", "detect_beats", "find_beats", "detect_scenes", "beats"], order: ["media", "find"], example: ["media": "song.mp3", "find": "beats", "markers": true], run: Media.analyze),
        Op("remove_media", .media, .changes, "Takes media out of the project. The files themselves stay on the disk", [
            .media, Arg("clips", .flag, "Also removes the clips that show it", aliases: ["force", "with_clips"]),
        ], aliases: ["delete_media"], order: ["media"], example: ["media": "m3"], run: Media.remove),
        Op("relink_media", .media, .changes, "Connects media to its file again after the file was moved, or swaps it for another file", [
            .media.renamed("media", aliases: ["item", "id", "media_id"]), .need("file", .file, "Full path of the file", aliases: ["path", "to", "new_file", "new_path"]),
        ], aliases: ["relink", "relocate_media"], order: ["media", "file"], example: ["media": "m3", "file": "<path of the file>"], run: Media.relink),
    ]
}

extension Arg {
    func renamed(_ name: String, aliases: [String]) -> Arg { Arg(name, kind, help, required: required, aliases: aliases) }
}

enum Media {
    // MARK: Bringing files in

    /// Looks at files in parallel. What can't be read is told instead of stopping the rest.
    static func probe(_ paths: [String], _ call: Call) throws -> [MediaItem] {
        var out: [MediaItem] = [], bad: [String] = [], odd = false
        let tools = call.engine.tools
        for (p, r) in zip(paths, Tools.parallel(paths) { p in Result { try tools.probe(p) } }) {
            switch r {
            case .success(let m): out.append(m)
            case .failure(let e):
                bad.append("\(e)")
                odd = odd || MediaProbe.converter != nil && MediaProbe.needsConversion(URL(fileURLWithPath: p))
            }
        }
        let hint = odd ? "import_media with \"convert\": true makes a copy that works." : nil
        if out.isEmpty, let e = bad.first { throw CommandError((bad.count == 1 ? e : "None of the \(bad.count) files could be brought in. \(e)") + (hint.map { " Or: \($0)" } ?? "")) }
        bad.prefix(8).forEach(call.warn)
        if bad.count > 8 { call.warn("\(bad.count - 8) more files could not be read either.") }
        if let hint { call.warn(hint) }
        for m in out { if let f = MediaProbe.flaw(m, project: "") { call.warn(f) } }
        return out
    }

    /// Files that are going to be in the project. Of what lies in a folder for temporary things it gets a copy of its own.
    static func kept(_ list: [MediaItem], _ call: Call, replaces: Bool = false) throws -> [MediaItem] {
        let p = try call.project(), stock = Dictionary(p.media.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        call.engine.remember(filesOf: list.map(\.path), in: p.id)
        var copied = false
        let out = try list.map { m -> MediaItem in
            guard m.path.hasPrefix("/"), case let u = URL(fileURLWithPath: m.path), case let own = try call.copies.kept(u, project: p.id), own != u else { return m }
            var n = try MediaProbe.copy(own, of: m)
            n.path = Places.path(own, project: p.id)
            n.bookmark = nil
            copied = copied || stock[n.path] == nil
            if !replaces, own.lastPathComponent != u.lastPathComponent, let old = stock["asset:" + u.lastPathComponent] {
                call.onceDone("The project has another “\(u.lastPathComponent)” already, \(old.id). To put this one in its place, in all its clips: \(Show.call("relink_media", ["project": .string(p.id), "media": .string(old.id), "file": .string(m.path)])).")
            }
            return n
        }
        // Once for each project, and not with every file.
        if copied, !stock.keys.contains(where: { $0.hasPrefix("asset:") }) { call.onceDone("What lies in a folder for temporary things is copied into the project, so it stays when that folder is emptied.") }
        return out
    }

    /// The copies a project has of files that had to be converted, by the paths of those. (One that was changed since is another file.)
    private static func converts(_ paths: [String], _ f: Finder) -> [String: (item: MediaItem, file: URL)] {
        let own = f.project.media.filter { $0.path.hasPrefix("asset:") }.compactMap { m in Places.file(m, project: f.project.id).map { (item: m, file: $0) } }
        let known = Dictionary(own.flatMap { o in Places.origins(of: o.file).map { ($0, o) } }, uniquingKeysWith: { a, _ in a })
        func facts(_ u: URL) -> (size: Int, date: Date)? {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = v.fileSize, let date = v.contentModificationDate else { return nil }
            return (size, date)
        }
        return Dictionary(paths.compactMap { p in
            let u = Tools.place(p)
            // (What was copied as it is has its size.)
            guard let o = known[u.path], let a = facts(u), let b = facts(o.file), a.size != b.size, a.date <= b.date, MediaProbe.needsConversion(u) else { return nil }
            return (p, o)
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Copies that work, in the project's folder, in place of files macOS can't open.
    /// - Parameter made: gets those that are ready. When the program is stopped before they are in the project, they go away with it.
    private static func converted(_ paths: [String], _ call: Call, project: ID, _ made: inout [URL]) throws -> [String] {
        let odd = paths.filter { MediaProbe.needsConversion(URL(fileURLWithPath: $0)) }, folder = Places.assets(project)
        guard !odd.isEmpty else { return paths }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try paths.map { p in
            guard let i = odd.firstIndex(of: p) else { return p }
            let u = URL(fileURLWithPath: p)
            let new = try MediaProbe.convert(u, to: folder) { call.progress((Double(i) + $0) / Double(odd.count), "Converting \(u.lastPathComponent)"); return true }
            Exporter.note(new, isLoose: true)
            Places.note(new, from: u)
            made.append(new)
            call.copies.add(new, project, isNew: true)
            call.warn("“\(u.lastPathComponent)” was converted: the project uses a copy in its own folder.")
            return new.path
        }
    }

    /// Fills in what pictures show, as long as there is time.
    static func describe(_ list: [MediaItem], _ call: Call, project: ID, limit: Double = 15) -> [MediaItem] {
        let tools = call.engine.tools, end = Date().addingTimeInterval(limit), total = Double(max(1, list.count))
        final class Count: @unchecked Sendable { var n = 0; let lock = NSLock(); func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n } }
        let count = Count()
        return Tools.parallel(list, width: 3) { m in
            defer { call.progress(Double(count.next()) / total, "Looking at \(m.name)") }
            guard m.kind != .audio, m.labels == nil, Date() < end, let i = try? tools.picture(of: m, project: project, at: m.duration / 2) else { return m }
            var x = m
            let d = Analysis.see(i)
            let words = d.labels.prefix(8).map(\.name) + (d.faces > 0 ? [Read.count(d.faces, "face")] : []) + d.text.prefix(2).map { "“\($0.prefix(40))”" }
            if !words.isEmpty { x.labels = words }
            return x
        }
    }

    /// What our lists say about a file behind its name: "video 1920×1080, 6 s long, 30 fps, silent, not on the timeline (sky, water)".
    private static let facts = #"^[ ,(–-]*(video|image|audio)\b( \d+[×x]\d+)?(,? ([\d.:]+( \([\d.]+ s\)| s)? long|[\d.]+ s\b|[\d.]+ fps|silent|\d+ bpm|\d+ shots?|not on the timeline|used \d+×))*( \((?![^()]*\bm\d+\b)([^()]|\([^()]*\))*\))*|^ \(on the timeline as [^()]*\)"#

    private static let fact = #"^(\d[\d:. ()s]*long|[\d.]+ fps|silent|\d+ (bpm|shots?)|not on the timeline|used \d+×)$"#

    /// The ids, names and paths in what is to name media, however they are written: a list, one text with commas, “and” or line breaks, lines of our own
    /// lists, {"path": …}. What fits nothing stays in it, to be told.
    static func names(_ j: JSON, _ f: Finder, _ call: Call) -> [String] {
        let media = f.project.media, ids = Dictionary(media.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let called = media.map { m in (id: m.id, names: [m.name, (m.place as NSString).lastPathComponent].map { $0.lowercased() }) }, exact = Set(called.flatMap { $0.names + [$0.id.lowercased()] })
        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines)).replacingOccurrences(of: #"^((and\s+)?then|and|plus|[&+|–*•-])(\s+|$)|\s+((and\s+)?then|and|plus|[&+|])$"#, with: "", options: [.regularExpression, .caseInsensitive]) }
        func isPath(_ w: String) -> Bool { ["/", "~", "file://"].contains { w.hasPrefix($0) } }
        func ends(_ w: String) -> Bool { MediaProbe.kind(ending: (Tools.plain(w) as NSString).pathExtension) != nil }
        func isID(_ w: String) -> Bool { w.range(of: #"^[mMcC]\d+$"#, options: .regularExpression) != nil }
        /// One file, whatever signs are in its name.
        func one(_ w: String) -> String? { [w, Tools.plain(w)].first { exact.contains($0.lowercased()) || $0.contains { $0.isLetter || $0.isNumber } && FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) } }
        func fits(_ w: String) -> Bool { one(w) != nil || isPath(Tools.plain(w)) && ends(w) || !f.item(w).isEmpty }
        /// Whether that holds for the name of another file, in small letters.
        func others(than m: MediaItem, _ test: (String) -> Bool) -> Bool { called.contains { $0.id != m.id && $0.names.contains { $0.utf8.count > 1 && test($0) } } }
        /// In the folder the other files came from. (Two of that name are told by who looks there again.)
        func isBeside(_ w: String) -> Bool { do { return try beside(Tools.plain(w), f.project, call) != nil } catch { return true } }
        /// "m1 and m2", "m1 m2", "m1–m3", "/a/x.mp4 /a/y.mp4": what can't be a single name.
        func several(_ w: String) -> [String]? {
            let words = w.split { " \t&+".contains($0) }.map(String.init).filter { $0.lowercased() != "and" }
            if words.count > 1, words.allSatisfy(isID) { return words }
            if w.range(of: #"^m\d+\s*(-|–|—|to|\.\.+|…)\s*m\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                let n = w.split { !$0.isNumber }.compactMap { Int($0) }, all = media.filter { m in isID(m.id) && Int(m.id.dropFirst()).map { $0 >= n.min()! && $0 <= n.max()! } ?? false }
                return n.allSatisfy { ids["m\($0)"] != nil } ? all.map(\.id) : nil
            }
            let parts = w.replacingOccurrences(of: #"\s+(and|&|\+)\s+|\s+(?=["'“‘]?(/|~/|file://))"#, with: "\n", options: [.regularExpression, .caseInsensitive]).components(separatedBy: "\n").map(trimmed)
            guard parts.count > 1, parts.allSatisfy({ several($0) != nil || fits($0) }) || parts.allSatisfy({ fits($0) || ends($0) }) && !isBeside(w) else { return nil }
            return parts.flatMap { several($0) ?? [one($0) ?? Tools.plain($0)] }
        }
        /// With commas between them, which names may have as well: as much as is one name stays one.
        func list(_ text: String) -> [String] {
            let s = trimmed(text)
            if let w = one(s) { return [w] }
            guard s.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
            // All of it is known, whatever stands between the names and in them: “Rome, Italy and salt and pepper” can be two.
            var all: [Range<String.Index>] = [], sure: [String] = [], from = s.startIndex
            while s.utf8.count < 40_000, let r = s.range(of: #"\s*[,;]\s*((and|&)\s+)?|\s+(and|&|\+)\s+"#, options: [.regularExpression, .caseInsensitive], range: from..<s.endIndex) { all.append(from..<r.lowerBound); from = r.upperBound }
            all.append(from..<s.endIndex)
            var i = 0
            while i < all.count, let (n, name) = (i + 1...min(all.count, i + 6)).reversed().lazy.compactMap({ n in one(String(s[all[i].lowerBound..<all[n - 1].upperBound])).map { (n, $0) } }).first { sure.append(name); i = n }
            if i == all.count { return sure }
            let parts = s.split { ",;".contains($0) }, far = parts.count > 2000 ? 1 : 6
            var out: [String] = []
            i = 0
            func join(_ n: Int) -> String { trimmed(String(s[parts[i].startIndex..<parts[n - 1].endIndex])) }
            while i < parts.count {
                let w = join(i + 1), last = min(parts.count, i + far)
                if w.isEmpty { i += 1; continue }
                let sure = (i + 1...last).reversed().lazy.compactMap { n in one(join(n)).map { (n, $0) } }.first
                if let (n, name) = sure, n > i + 1 { out.append(name); i = n; continue }
                if last > i + 1, !isPath(w), !ends(w), !fits(trimmed(String(parts[i + 1]))), let n = (i + 2...last).reversed().first(where: { (parts.count < 7 || ends(join($0))) && isBeside(join($0)) }) { out.append(Tools.plain(join(n))); i = n; continue }
                if let more = sure.map({ [$0.1] }) ?? several(w) ?? (parts.count > 2000 || ends(w) || !f.item(w).isEmpty ? [Tools.plain(w)] : nil) { out += more; i += 1; continue }
                // What isn't there goes on up to its ending: “/a/Rome, Italy.mp4”.
                if let n = (i + 1..<max(last, i + 1)).first(where: { k in let p = trimmed(String(parts[k])); return isPath(p) || ends(p) || !f.item(p).isEmpty }), case let p = trimmed(String(parts[n])), !isPath(p), f.item(p).isEmpty { out.append(Tools.plain(join(n + 1))); i = n + 1; continue }
                if parts.count == 1 || w.range(of: fact, options: .regularExpression) == nil { out.append(Tools.plain(w)) }
                i += 1
            }
            return out
        }
        func text(_ s: String) -> [String] {
            var s = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let w = one(s) { return [w] }
            if s.hasPrefix("["), s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
            let lines = s.split(whereSeparator: \.isNewline).map(String.init)
            if lines.count > 1 { return lines.flatMap(text) }
            if s.utf8.count > 40_000 { return list(s) }
            // (“m1 / m2”: a lone “/” is no path. It is the whole disk.)
            s = s.replacingOccurrences(of: #"\s+/\s+"#, with: ", ", options: .regularExpression)
            // "- m1 “coast”", "2. Rome, Italy"
            if let r = s.range(of: #"^([-*•–]|\d+[.)])\s+(?=\S)"#, options: .regularExpression) { s = String(s[r.upperBound...]) }
            // An id and the name beside it are one file, and what it is like says nothing new.
            let how: String.CompareOptions = [.regularExpression, .caseInsensitive]
            var out: [String] = [], from = s.startIndex, at = s.startIndex
            while let r = s.range(of: #"(?<![\p{L}\p{N}/._-])[mM]\d+(?![\p{L}\p{N}/._-])"#, options: .regularExpression, range: at..<s.endIndex) {
                at = r.upperBound
                guard let m = ids[s[r].lowercased()] else { continue }
                let name = [(m.place as NSString).lastPathComponent, m.name].map(NSRegularExpression.escapedPattern).joined(separator: "|"), lead = s.range(of: #"^\s*[:=–—-]?\s*"#, options: how, range: at..<s.endIndex)?.upperBound ?? at
                var start = r.lowerBound
                if let n = s.range(of: #"^[“"„«‘'`(](\#(name))([”"“»’'`)]|$)"#, options: how, range: lead..<s.endIndex) { at = n.upperBound }
                // "m1 - Rome, Italy.mov". (“hills 2” is another one than “hills”.)
                else if let n = s.range(of: #"^(\#(name))(?![\p{L}\p{N}])"#, options: how, range: lead..<s.endIndex), case let here = s[lead...].prefix(300).lowercased(), case let own = s[n].utf8.count, !others(than: m, { $0.utf8.count > own && here.hasPrefix($0) }) { at = n.upperBound }
                // "Rome, Italy (m1)"
                else if let n = s.range(of: #"(?<![\p{L}\p{N}])["'“‘`]?(\#(name))["'”’`]?\s*[(\[]$"#, options: how, range: (s.index(r.lowerBound, offsetBy: -300, limitedBy: from) ?? from)..<r.lowerBound) { (start, at) = (n.lowerBound, s.range(of: #"^[)\]]"#, options: how, range: at..<s.endIndex)?.upperBound ?? at) }
                else if s.range(of: #"^ (video|image|audio)\b"#, options: .regularExpression, range: at..<s.endIndex) == nil { continue }
                var head = trimmed(String(s[from..<start]))
                // "the video m1 “coast”, song m2 “beat”": what it is, when that stands alone there and is no other file.
                if let n = head.range(of: #"(?<!\S)(first\s+)?(the\s+)?(first|video|clip|file|image|photo|picture|song|sound|audio|music|media)$"#, options: how), case let word = head[n].lowercased(), !others(than: m, { $0 == word }) {
                    let before = head[..<n.lowerBound].trimmingCharacters(in: .whitespaces)
                    if before.isEmpty || trimmed(before) != before { head = before }
                }
                out += list(head)
                out.append(m.id)
                if let n = s.range(of: facts, options: .regularExpression, range: at..<s.endIndex) { at = n.upperBound }
                for x in [" (\((m.place as NSString).lastPathComponent))", " MISSING: \(m.path)", " \(m.path)", " notes: \(m.notes ?? "")"] where s[at...].hasPrefix(x) { at = s.index(at, offsetBy: x.count) }
                // Up to the next comma it is still about this one, unless another file is in it.
                let end = s.range(of: #"[,;]|\s(and|&|\+)\s|\s(?=m\d+\b|/|~/|file://)"#, options: how, range: at..<s.endIndex)?.lowerBound ?? s.endIndex, more = trimmed(String(s[at..<end])).trimmingCharacters(in: CharacterSet(charactersIn: " –—-")), small = more.lowercased()
                func isWord(_ n: String) -> Bool { small.range(of: n).map { r in ![small[..<r.lowerBound].last, small[r.upperBound...].first].contains { $0.map { $0.isLetter || $0.isNumber } ?? false } } ?? false }
                if !more.isEmpty, ends(more) || others(than: m, isWord) { (from, at) = (at, end); continue }
                if more.contains(where: { $0.isLetter || $0.isNumber }), more.range(of: fact, options: .regularExpression) == nil { call.warn("“\(more)” behind \(m.label) says nothing about which file it is, so it was left out.") }
                (at, from) = (end, end)
            }
            return out + list(String(s[from...]))
        }
        func all(_ j: JSON) -> [String] {
            if let a = j.array {
                // An entry of a list is one thing, unless there is more than one in it.
                return a.flatMap { x -> [String] in let w = all(x); return w.count > 1 && !w.contains(where: fits) ? x.text.map { [Tools.plain($0)] } ?? w : w }
            }
            guard let o = j.object else { return j.text.map(text) ?? [] }
            guard let v = j.field("id", "media", "path", "file", "src", "source", "url", "name", "files", "paths") else { return [j.string()] }
            // (A description of ours has more in it, and that says nothing new.)
            let more = o["kind"] == nil ? o.keys.filter { k in Easing.key(k) != "name" && call.op.arg(k).map { ![.media, .files].contains($0.kind) } ?? false }.sorted() : []
            if !more.isEmpty { call.warn("\(Read.list(more.map { "“\($0)”" })) \(more.count == 1 ? "belongs" : "belong") beside “\(call.op.args.first { [.media, .files].contains($0.kind) }?.name ?? "media")” and not into it, so only the file was taken from there.") }
            return all(v)
        }
        return all(j).map(f.meant)
    }

    /// What an argument names: media of the project, or files that aren't in it yet (looked at, but not added).
    /// `clips`: those on the timeline stand for their files. `looks`: they are only looked at, and don't get into the project.
    static func sources(_ j: JSON, _ call: Call, _ f: Finder, clips: Bool = false, looks: Bool = false) throws -> [MediaItem] {
        let words = names(j, f, call)
        if words.isEmpty { throw CommandError("Say which media. \(f.stock())") }
        let list = try words.flatMap { w -> [MediaItem] in
            let known = f.item(w)
            if known.count == 1 || known.count > 1 && ["all", "videos", "images", "photos", "audio", "music", "pictures", "sounds"].contains(Easing.key(w)) { return known }
            if known.count > 1 { throw CommandError(f.several(w, known)) }
            guard w.hasPrefix("/") || w.hasPrefix("~") || w.contains("/") && FileManager.default.fileExists(atPath: w) else {
                let old = f.project.comps.flatMap(\.clips).first { $0.id == w }
                if clips || looks, let m = f.project.item(old?.media) { return [m] }
                // "c10", where m10 is a file and no clip has that number.
                if old == nil, w.range(of: #"^[cC]\d+$"#, options: .regularExpression) != nil, let m = f.project.item("m" + w.dropFirst()) { call.warn("There is no “\(w)”, so the file \(m.label) was taken."); return [m] }
                if old == nil, let path = try beside(w, f.project, call) {
                    call.warn("“\(w)” was taken from the folder the other files came from: \(path).")
                    let found = try probe(try Tools.files([path]).files, call)
                    return looks ? found : try kept(found, call)
                }
                if old == nil, case let like = f.called(w, like: true), like.count == 1 { call.warn("There is no “\(w)”, so \(like[0].label) (\((like[0].place as NSString).lastPathComponent)) was taken."); return like }
                throw CommandError(old.map { "\($0.label) is on the timeline already, at \(Show.span($0)). Change it with set or animate; duplicate makes a second one." } ?? f.noMedia(w))
            }
            if !FileManager.default.fileExists(atPath: Tools.place(w).path), !w.contains("*"), case let m = f.copies(of: w), m.count == 1 { return m }
            if let own = converts([w], f)[w] { return [own.item] }
            let found = try probe(try Tools.files([w]).files, call)
            return looks ? found : try kept(found, call)
        }
        for m in list.filter({ f.project.item($0.id) != nil && Places.file($0, project: f.project.id) == nil }).prefix(4) { call.onceDone("The file of \(m.label) is missing: \(m.path). Its clips are empty until relink_media says where it is.") }
        return list
    }

    /// The file of that name in the folder the project's files came from, and only there. After two files with their full paths the others were often
    /// named without one.
    static func beside(_ name: String, _ p: Project, _ call: Call) throws -> String? {
        guard name.count > 2, name.count < 200, !name.hasPrefix("."), !name.contains("/"), !name.contains("*") else { return nil }
        let dirs = (call.engine.folders(of: p.id) + p.media.map(\.path).filter { $0.hasPrefix("/") }.map { ($0 as NSString).deletingLastPathComponent }).reduce(into: [String]()) { if !$0.contains($1), $0.count < 8 { $0.append($1) } }
        var hits = dirs.map { ($0 as NSString).appendingPathComponent(name) }.filter { FileManager.default.fileExists(atPath: $0) }
        // Without its ending, when only one file is called that.
        if hits.isEmpty, (name as NSString).pathExtension.isEmpty { hits = dirs.flatMap { d in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { ($0 as NSString).deletingPathExtension.lowercased() == name.lowercased() }.map { (d as NSString).appendingPathComponent($0) } } }
        hits = hits.filter { (try? Tools.files([$0]).files.count) == 1 }
        if hits.count > 1 { throw CommandError("There \(hits.count == 2 ? "are two files" : "are \(hits.count) files") “\(name)”: \(Read.list(Array(hits.prefix(4)))). Send the full path of the one you mean.") }
        return hits.first.map { Tools.place($0).path }
    }

    static func importFiles(_ call: Call) throws -> CommandResult {
        let id = try call.projectID(), f = try call.finder(call.project()), stock = f.project.media, whole = names(call["files"] ?? .null, f, call)
        guard !whole.isEmpty else { throw CommandError("“files” takes the full paths of files or folders, as they were given to you.") }
        func isThere(_ w: String) -> Bool { FileManager.default.fileExists(atPath: (w as NSString).expandingTildeInPath) }
        // Models name what is there already by its file, wherever they think that is.
        var there: [MediaItem] = [], others: [String] = []
        for w in whole {
            let k = Easing.key((w as NSString).lastPathComponent), isNew = isThere(w) || w.contains("*") || k.isEmpty
            if !isNew, let m = stock.first(where: { Finder.file($0) == k || Easing.key($0.name) == k || $0.id == w }) { there.append(m); continue }
            if !isNew, let path = try beside(w, f.project, call) { others.append(path); continue }
            guard !isNew, let m = f.called(w, like: true).first else { others.append(w); continue }
            call.warn("There is no “\((w as NSString).lastPathComponent)”, but \(m.label) (\((m.place as NSString).lastPathComponent)).")
            there.append(m)
        }
        if others.isEmpty {
            let clips = try call.finder(call.project()).comp.clips.filter { k in there.contains { $0.id == k.media } }
            let next = try Show.next(call.project(), idle: true) ?? (clips.isEmpty ? "Use \(there.count == 1 ? "it" : "them"): \(Show.call("add_clip", ["project": .string(id), "media": .string(there.map(\.id).joined(separator: ", "))]))." : "On the timeline: \(Finder.some(clips, 8)).")
            return CommandResult("Nothing to import: \(there.map(\.label).joined(separator: ", ")) \(there.count == 1 ? "is" : "are") in the project already. \(next)", data: ["media": .list(there.map(\.id))])
        }
        if let s = others.lazy.compactMap(Missing.stands).first { throw CommandError(s) }
        // (Looked for in whatever folder this program was started from, the answer named a place that has nothing to do with it.)
        let bare = others.filter { !$0.hasPrefix("/") && !$0.hasPrefix("~") && !$0.contains("*") && !isThere($0) }
        let lost = "\(Read.list(bare.prefix(6).map { "“\($0)”" })) \(bare.count > 1 ? "are names and not places: send their full paths" : "is \(bare.first?.contains("/") ?? false ? "only the end of a path" : "a name and not a place"): send its full path"), from the first / on, as you were given \(bare.count == 1 ? "it" : "them")."
        if bare.count == others.count { throw CommandError(lost + (stock.isEmpty ? "" : " In the project already: \(stock.prefix(20).map(\.label).joined(separator: ", ")).")) }
        if !there.isEmpty { call.warn("\(there.map(\.label).joined(separator: ", ")) \(there.count == 1 ? "is" : "are") in the project already.") }
        if !bare.isEmpty { call.warn(lost) }
        let found: (files: [String], skipped: Int, missing: [String])
        do { found = try Tools.files(others.filter { !bare.contains($0) }) } catch let e as CommandError where !stock.isEmpty {
            let clips = try call.finder(call.project()).comp.clips
            func place(_ m: MediaItem) -> String { let k = clips.filter { $0.media == m.id }.map(\.id); return k.isEmpty ? "" : " (on the timeline as \(Read.list(Array(k.prefix(3))))\(k.count > 3 ? "…" : ""))" }
            throw CommandError("\(e)\nIn the project already: \(stock.prefix(20).map { $0.label + place($0) }.joined(separator: ", "))\(stock.count > 20 ? "…" : ""). \(stock.count == 1 ? "It needs" : "They need") no import: use \(stock.count == 1 ? "its id" : "these ids").")
        }
        found.missing.prefix(8).forEach(call.warn)
        if found.skipped > 0 { call.warn("\(Read.count(found.skipped, "other file")) in the folder can't be used in a video and stayed out.") }
        if found.files.count > 500 { throw CommandError("That is \(found.files.count) files. Import at most 500 at a time.") }
        let old = Dictionary(try call.project().media.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        var made: [URL] = []
        defer { for u in made { Exporter.note(u, isLoose: false) } }
        let done = converts(found.files, f), files = found.files.map { done[$0]?.file.path ?? $0 }
        var items = try probe(try call.flag("convert") ?? false ? converted(files, call, project: id, &made) : files, call)
        // What lies in the project's own folder goes wherever the project goes.
        for i in items.indices { items[i].path = Places.path(URL(fileURLWithPath: items[i].path), project: id) }
        items = try kept(items, call)
        let order = Dictionary(items.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
        func isKnown(_ m: MediaItem) -> Bool { old[m.path] == .some(m.bytes) }
        let changed = items.filter { old[$0.path] != nil && !isKnown($0) }.count
        if try call.flag("describe") ?? true { items = describe(items.filter { !isKnown($0) }, call, project: id) + items.filter(isKnown) }
        items.sort { (order[$0.path] ?? 0) < (order[$1.path] ?? 0) }
        for u in made { Exporter.note(u, isLoose: false) }
        let (all, new): ([MediaItem], Int) = try call.edit { p in
            let n = p.media.count
            let all = items.map { Edits.media($0, in: &p) }
            return ((all, p.media.count - n), "Import \(items.count == 1 ? "“\(items[0].name)”" : "\(items.count) files")")
        }
        let lines = all.prefix(60).map { m in "  " + Summary.line(m, uses: 1, gone: false) + (old[m.path] == nil ? "" : isKnown(m) ? " (was there already)" : " (was there already; the file was changed since, so it was read again)") }
        return CommandResult("\(new > 0 ? "Imported \(Read.count(new, "file"))" : changed > 0 ? "Read \(Read.count(changed, "changed file")) again" : "Nothing new: \(all.count == 1 ? "this file is" : "these files are") in the project already"):\n" + lines.joined(separator: "\n") + (all.count > 60 ? "\n  … and \(all.count - 60) more" : "") + (Show.next(try call.project(), idle: true).map { "\n\($0)" } ?? ""),
                             data: ["media": .list(all.map(\.id)), "items": .array(all.prefix(60).map { ["id": .string($0.id), "name": .string($0.name), "kind": .string($0.kind.rawValue), "duration": .number($0.duration.tidy), "width": .num($0.width), "height": .num($0.height), "sound": .bool($0.kind == .audio || $0.hasAudio)] })])
    }

    static func list(_ call: Call) throws -> CommandResult {
        let p = try call.project(), q = try call.text("query") ?? "", k = Easing.key(q)
        let kinds: [String: MediaKind] = ["video": .video, "videos": .video, "image": .image, "images": .image, "photo": .image, "photos": .image, "picture": .image, "pictures": .image, "audio": .audio, "music": .audio, "sound": .audio, "sounds": .audio]
        let list = p.media.filter { m in kinds[k].map { m.kind == $0 } ?? (k.isEmpty || Easing.key(m.name).contains(k) || (m.labels ?? []).contains { Easing.key($0).contains(k) }) }
        guard !list.isEmpty else { return CommandResult(p.media.isEmpty ? "“\(p.name)” has no media yet. Bring some in with import_media." : "No media of “\(p.name)” fits “\(q)”. It has \(Read.count(p.media.count, "item")): \(p.media.prefix(20).map(\.label).joined(separator: ", "))\(p.media.count > 20 ? "…" : "").", data: ["media": []]) }
        let used = Dictionary(p.comps.flatMap(\.clips).compactMap(\.media).map { ($0, 1) }, uniquingKeysWith: +)
        return CommandResult("\(Read.count(list.count, "item")):\n" + list.prefix(150).map { Summary.line($0, uses: used[$0.id] ?? 0, gone: Places.file($0, project: p.id) == nil, full: true) }.joined(separator: "\n") + (list.count > 150 ? "\n… and \(list.count - 150) more; use “query”" : ""), data: ["media": .list(list.map(\.id))])
    }

    /// One media item for commands that look at a file. It doesn't have to be in the project.
    private static func one(_ call: Call, _ p: Project, looks: Bool) throws -> MediaItem {
        let f = try call.finder(p), j = try wanted(call, p, f), m = try sources(j, call, f, looks: looks)
        guard m.count == 1 else { throw CommandError("One at a time: \(Read.quoted(j)) is \(m.count) media items: \(m.prefix(12).map(\.label).joined(separator: ", ")).") }
        guard Places.file(m[0], project: p.id) != nil else { throw CommandError("The file of \(m[0].label) is gone: \(m[0].path). Say where it is now with relink_media.") }
        return m[0]
    }

    /// What to look at. Where there is only one thing it can be, it needs no name.
    private static func wanted(_ call: Call, _ p: Project, _ f: Finder) throws -> JSON {
        if let j = call["media"] { return j }
        if p.media.count == 1 { return .string(p.media[0].id) }
        guard !p.media.isEmpty else { throw CommandError("Say which media. \(f.stock())") }
        if call.op.name != "analyze_media" { return "all" }
        let asked = try Set(call.names("find").compactMap(finding)), songs = p.media.filter { $0.kind == .audio }
        let fit = !asked.isDisjoint(with: ["scenes", "content"]) ? p.media.filter { $0.kind == .video } : !songs.isEmpty && asked.isDisjoint(with: ["silence", "sounds", "words"]) ? songs : p.media.filter { $0.kind == .audio || $0.hasAudio }
        guard fit.count == 1 else { throw CommandError("Say which media. \(f.stock())") }
        return .string(fit[0].id)
    }

    // MARK: Looking

    /// What a picture shows, for those who can't look at it.
    static func words(_ s: Analysis.Seen, colors: Bool = false) -> String {
        var w = s.labels.prefix(6).map(\.name)
        if s.faces > 0 { w.append(Read.count(s.faces, "face")) } else if s.people > 0 { w.append(s.people == 1 ? "1 person" : "\(s.people) people") }
        if !s.text.isEmpty { w.append("text “\(s.text.joined(separator: " / ").prefix(120))”") }
        if s.brightness < 0.25 { w.append("dark") } else if s.brightness > 0.85 { w.append("very bright") }
        if s.sharpness < 0.3 { w.append("blurred") }
        if colors, !s.colors.isEmpty { w.append("colors \(s.colors.prefix(4).joined(separator: " "))") }
        return w.isEmpty ? "nothing that has a name" : w.joined(separator: ", ")
    }

    /// The shots of a video in words, and where it is best.
    private static func words(_ f: Analysis.Footage, _ most: Int) -> String {
        let shots = f.shots.prefix(most).map { "  \(Show.span($0.start, $0.end)) \(words($0.seen))" }.joined(separator: "\n")
        let best = f.best.map { "\(Show.time($0.time)) (\($0.why))" }.joined(separator: "; ")
        return "What it shows:\n\(shots)\(f.shots.count > most ? "\n  … and \(f.shots.count - most) more shots" : "")\(best.isEmpty ? "" : "\nBest moments: \(best).")"
    }

    /// Several files under each other, with a few frames of each.
    private static func rows(_ all: [MediaItem], _ p: Project, _ call: Call) throws -> CommandResult {
        let list = all.filter { $0.kind != .audio && Places.file($0, project: p.id) != nil }, most = 10, tools = call.engine.tools
        guard !list.isEmpty else { throw CommandError("There is no picture in any of these: \(Read.list(all.prefix(12).map(\.label))).") }
        var rows: [CGImage] = [], said: [String] = []
        for (i, m) in list.prefix(most).enumerated() {
            call.progress(Double(i) / Double(min(most, list.count)), "Looking at \(m.name)")
            let n = m.kind == .image ? 1 : 4, times = (0..<n).map { (Double($0) + 0.5) / Double(n) * m.duration }
            guard let row = try? Exporter.contactSheet(Tools.stage(m, project: p.id), times: times, columns: 4, width: 960, engine: tools.engine) else { call.warn("\(m.label) can't be shown."); continue }
            rows.append(row)
            // What it shows is only said when the project doesn't know it yet.
            let middle = m.labels?.isEmpty == false ? nil : try? tools.picture(of: m, project: p.id, at: m.duration / 2)
            said.append("\(rows.count). \(Summary.line(m, uses: 1, gone: false))\(middle.map { ", in the middle \(words(Analysis.see($0)))" } ?? "")")
        }
        guard let picture = stack(rows) else { throw CommandError("None of these can be shown.") }
        if list.count > most { call.warn("Only the first \(most) of \(list.count). For the others name them.") }
        return CommandResult("A row for each file, with 4 moments of a video from its start to its end:\n\(said.joined(separator: "\n"))\nMore of one: look_at_media with only that one.", data: ["media": .list(list.prefix(most).map(\.id))], picture: try Tools.encode(picture))
    }

    /// Pictures under each other.
    private static func stack(_ rows: [CGImage]) -> CGImage? {
        guard let w = rows.map(\.width).max(), let space = rows.first?.colorSpace,
              let g = CGContext(data: nil, width: w, height: rows.reduce(0) { $0 + $1.height }, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var y = g.height
        for r in rows { y -= r.height; g.draw(r, in: CGRect(x: 0, y: y, width: r.width, height: r.height)) }
        return g.makeImage()
    }

    /// The media a command names, when there are several.
    private static func several(_ call: Call, _ p: Project) throws -> [MediaItem]? {
        let f = try call.finder(p), all = try sources(try wanted(call, p, f), call, f, looks: true)
        return all.count > 1 ? all : nil
    }

    static func look(_ call: Call) throws -> CommandResult {
        // A file can be looked at before there is any project.
        let alone = try call["project"] == nil && call["media"]?.string().contains("/") ?? false && call.draft == nil && call.engine.host.projects().isEmpty
        let p = try alone ? Project(id: "none", name: "None") : call.project()
        if let all = try several(call, p) { return try rows(all, p, call) }
        let m = try one(call, p, looks: true), tools = call.engine.tools
        if m.kind == .audio {
            let e = try Energy(m, project: p.id)
            return CommandResult("\(Summary.line(m, uses: 1, gone: false)). It is sound, so there is no picture. How loud it is: \(e.text).", data: ["media": .string(m.id), "sections": e.json])
        }
        let rate = FrameRate(m.fps), moments = m.kind == .video ? call["time"].map { Finder.second($0, rate: rate, length: m.duration) == nil ? Read.several($0) : [$0] } ?? [] : []
        if moments.count > 36 { call.warn("Only the first 36 of the \(moments.count) moments.") }
        let asked = try moments.prefix(36).map { j -> Double in
            guard let t = Finder.second(j, rate: rate, length: m.duration) else { throw CommandError("“time” is a time in the file, and \(Read.quoted(j)) isn't one. Use seconds (3.5), \"0:03.5\", \"12f\" for frames, \"50%\", \"start\", \"end\" or \"end-1\".") }
            guard t > -1e-6 else { throw CommandError("“time” is before the start. For a moment before the end write \"end-\((-t).short)\".") }
            // (Often the video that is being made is meant, and not one of its files.)
            if t > m.duration {
                let there = p.mainComp.clips.filter { $0.kind.isVisual && $0.enabled && $0.contains(t) }
                throw CommandError("\(m.label) is only \(Show.time(m.duration)) long.\(there.isEmpty ? "" : " At \(Show.time(t)) of the timeline there is \(Finder.some(there, 4)): \(Show.call("render_frame", ["project": .string(p.id), "at": .number(t.tidy)])).")")
            }
            return t
        }
        if m.kind == .image || asked.count == 1 {
            let t = asked.first ?? 0
            let i = try tools.picture(of: m, project: p.id, at: min(t, max(0, m.duration - 0.01)), side: 960), w = words(Analysis.see(i), colors: true)
            return CommandResult("\(m.label)\(m.kind == .video ? " at \(Show.time(t))" : ""), \(m.width)×\(m.height).\(w.isEmpty ? "" : " It shows: \(w).")", data: ["media": .string(m.id)], picture: try Tools.encode(i))
        }
        let n = try asked.isEmpty ? call.integer("count", 2...36) ?? 12 : asked.count, s = Tools.stage(m, project: p.id)
        let times = asked.isEmpty ? (0..<n).map { (Double($0) + 0.5) / Double(n) * m.duration } : asked, columns = m.width >= m.height ? 4 : 6
        let sheet = try Exporter.contactSheet(s, times: times, columns: min(columns, n), width: 1200, engine: tools.engine)
        var said = "", data: [String: JSON] = ["media": .string(m.id), "times": .array(times.map { .number(($0 * 100).rounded() / 100) })]
        if m.duration <= 180, let f = try? tools.footage(of: m, project: p.id) {
            said = words(f, 12)
            data["best"] = .array(f.best.map { .number($0.time.tidy) })
        } else {
            // Three looks tell most of what is in a long one.
            let seen = [0.15, 0.5, 0.85].compactMap { k in (try? tools.picture(of: m, project: p.id, at: m.duration * k)).map { "at \(Show.time(m.duration * k)) \(words(Analysis.see($0)))" } }
            said = "It shows: \(seen.joined(separator: "; ")).\nEvery shot of it, and its best moments: analyze_media with \"find\": \"content\"."
        }
        return CommandResult("\(Summary.line(m, uses: 1, gone: false))\(m.fps > 0 ? ", so \(Int((m.duration * m.fps).rounded())) frames" : ""). The picture shows \(n) moments of it, \(asked.isEmpty ? "from start to end, " : "")with their times in the file.\n\(said)", data: .object(data), picture: try Tools.encode(sheet))
    }

    // MARK: Analysis

    /// What can be found, with the beginnings of the words people use for it.
    private static let findings: [(name: String, words: [String])] = [
        ("beats", ["beat", "bpm", "tempo", "rhythm", "music", "marker"]), ("energy", ["en", "loud", "lev", "vol"]), ("scenes", ["sc", "shot", "cut"]),
        ("content", ["con", "best", "moment", "highlight", "desc", "label", "object", "face", "see", "show"]), ("silence", ["sil", "quiet", "pause"]),
        ("sounds", ["sound", "speech", "voice", "noise", "applause"]), ("words", ["word", "trans", "said", "say", "spoken", "text", "caption", "subtitle", "talk"]), ("all", ["all", "every"]),
    ]

    private static func finding(_ word: String) -> String? { let k = Easing.key(word); return findings.first { $0.words.contains { k.hasPrefix($0) } }?.name }

    /// How the step is called that only keeps what was found in a file. Nobody means that one with “the last change”.
    static let looked = "Analyze “"

    static func analyze(_ call: Call) throws -> CommandResult {
        let p = try call.project()
        if let all = try several(call, p) {
            // Beats are those of the music, even when the videos were named with it.
            let beats = try call.names("find").contains { w in findings[0].words.contains { Easing.key(w).hasPrefix($0) } }, songs = all.filter { $0.kind == .audio }, list = (beats && !songs.isEmpty ? songs : all.filter { $0.kind != .image }).prefix(12)
            guard !list.isEmpty else { throw CommandError("These are pictures: there is nothing to find in time. Use look_at_media to see them.") }
            var said: [String] = [], data: [JSON] = []
            for m in list {
                do {
                    let one = try call.but("media", .string(m.id)), r = try analyze(one)
                    call.join(one, changed: r.changed)
                    one.warnings.forEach(call.warn)
                    said.append(r.message); data.append(r.data)
                } catch let e as CommandError where list.count > 1 { said.append("\(m.label): \(e.message)") }
            }
            return CommandResult(said.joined(separator: "\n"), data: ["media": .array(data)])
        }
        let m = try one(call, p, looks: false), wantMarkers = try call.flag("markers") ?? call.names("find").contains { Easing.key($0).contains("marker") }
        let asked = Set(try call.names("find").map { w -> String in
            guard let f = finding(w) else { throw CommandError("“find” can be \(Read.list(findings.map(\.name), "or")), not “\(w)”.") }
            return f
        })
        let sound = m.kind == .audio || m.hasAudio
        let heard = ["beats", "energy", "silence", "sounds", "words"]
        func want(_ w: String, _ usual: Bool) -> Bool {
            // What is said has to be asked for: it takes long and needs a permission.
            asked.contains(w) || (asked.contains("all") && w != "words" && (heard.contains(w) ? sound : m.kind == .video)) || (asked.isEmpty && usual) || (w == "beats" && (wantMarkers || call.has("bpm")))
        }
        if m.kind == .audio, !asked.isDisjoint(with: ["scenes", "content"]) { throw CommandError("\(m.label) has no picture.") }
        guard m.kind != .image else { throw CommandError("\(m.label) is a picture: there is nothing to find in time. Use look_at_media to see it.") }
        if !sound, !asked.isDisjoint(with: heard) { throw CommandError("\(m.label) has no sound.") }
        var said: [String] = [], lists: [String] = [], data: [String: JSON] = ["media": .string(m.id)], new = m
        if want("beats", m.kind == .audio) {
            let b = try Analysis.beats(m, project: p.id, near: call.number("bpm"))
            new.keep(b)
            // Models look for the beat of the pictures, when it is the song's that counts.
            let songs = p.media.filter { $0.kind == .audio && $0.id != m.id }
            if m.kind == .video, asked.contains("beats"), let s = songs.first { call.warn("\(m.label) is a video. The beat to cut to is the one of the music: \(Show.call("analyze_media", ["project": .string(p.id), "media": .string(s.id), "find": "beats"])).") }
            said.append(!b.found ? "No beat was found, as in speech or free playing" : "\(Int(b.bpm.rounded())) bpm: \(b.beats.count) beats, the first at \(Show.time(b.beats[0]))\(b.bars.first.map { ", bars start at \(Show.time($0))" } ?? "")")
            data["bpm"] = .number((b.bpm * 10).rounded() / 10)
            data["beats"] = .num(b.beats.count)
            data["first_beats"] = .array(b.beats.prefix(16).map { .number(($0 * 1000).rounded() / 1000) })
        }
        if want("energy", m.kind == .audio) {
            let e = try Energy(m, project: p.id)
            said.append("Loudness: \(e.text)")
            data["sections"] = e.json
        }
        if want("scenes", m.kind == .video) {
            let s = try Analysis.scenes(m, project: p.id)
            new.scenes = s
            said.append(s.isEmpty ? "One shot from start to end" : "\(s.count + 1) shots; it cuts at \(s.prefix(40).map(Show.time).joined(separator: ", "))\(s.count > 40 ? "…" : "")")
            data["scenes"] = .array(s.prefix(200).map { .number(($0 * 1000).rounded() / 1000) })
        }
        if want("silence", false) {
            let found = try Speech.pauses(in: m, p.id, minimum: 0.5), s = found.silent
            said.append(s.isEmpty ? "No pauses\(found.talk == false ? ": nobody talks in it" : "")" : "\(Read.count(s.count, "pause")), \(Show.seconds(s.reduce(0) { $0 + $1.upperBound - $1.lowerBound })) in all: \(s.prefix(20).map { Show.span($0.lowerBound, $0.upperBound) }.joined(separator: ", "))\(s.count > 20 ? "…" : ""). remove_silence cuts them out")
            if let n = found.note { said.append("It \(n)") }
            data["silence"] = .array(s.prefix(200).map { [.number($0.lowerBound.tidy), .number($0.upperBound.tidy)] })
        }
        if want("content", m.kind == .video && m.duration <= 300) {
            call.progress(0.3, "Looking at \(m.name)")
            let f = try call.engine.tools.footage(of: new, project: p.id)
            lists.append(words(f, 40))
            new.labels = f.labels.isEmpty ? new.labels : Array(f.labels.prefix(8))
            data["best"] = .array(f.best.map { ["time": .number($0.time.tidy), "score": .number($0.score), "why": .string($0.why)] })
        }
        if want("sounds", false) {
            let s = try Analysis.sounds(m, project: p.id)
            // Each kind with its places, in the order they are first heard.
            let kinds = s.map(\.what).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let rows = kinds.prefix(12).map { k -> String in
                let at = s.filter { $0.what == k }
                return "  \(k) \(at.prefix(20).map { Show.span($0.start, $0.end) }.joined(separator: ", "))\(at.count > 20 ? "…" : "")"
            }
            lists.append(s.isEmpty ? "Neither speech nor music nor anything else could be made out in it." : "What is heard:\n" + rows.joined(separator: "\n"))
            data["sounds"] = .array(s.prefix(100).map { ["what": .string($0.what), "start": .number($0.start.tidy), "end": .number($0.end.tidy)] })
        }
        if want("words", false) {
            let w = try Speech.words(in: m, call, p.id), lines = Captions(words: w).cues
            if w.isEmpty { said.append("No words could be understood\(call.has("language") ? "" : "; “language” says which language it is")") }
            else { lists.append("What is said:\n" + lines.prefix(60).map { "  \(Show.span($0.start, $0.end)) \($0.text.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n") + (lines.count > 60 ? "\n  … and \(lines.count - 60) more lines" : "") + "\nadd_captions without “captions” puts it on the video.") }
            data["words"] = .array(w.prefix(400).map { [.number($0.start.tidy), .number($0.end.tidy), .string($0.text)] })
        }
        let (marks, name, isNew): (Int, String, Bool) = try call.edit { p in
            // Media that isn't in the project yet comes in, so what was found is kept.
            let had = p.media.count, known = Edits.media(m, in: &p)
            if let i = p.media.firstIndex(where: { $0.id == known.id }) {
                // (Measured once more they are not quite the same numbers.)
                if let b = new.beats, !(p.media[i].beats.map { old in old.count == b.count && zip(old, b).allSatisfy { abs($0 - $1) < 0.001 } } ?? false) { p.media[i].beats = b; p.media[i].bars = new.bars; p.media[i].bpm = new.bpm }
                p.media[i].scenes = new.scenes ?? p.media[i].scenes
                p.media[i].labels = new.labels ?? p.media[i].labels
            }
            data["media"] = .string(known.id)
            var n = 0
            // (Wind over the music has no beat, and takes nothing of the music's away.)
            if wantMarkers, let b = new.beats, !b.isEmpty { n = Timeline.markBeats(b, bars: new.bars ?? [], of: known.id, in: &p) }
            return ((n, known.label, p.media.count > had), n > 0 ? "Mark the beats of “\(m.name)”" : p.media.count > had ? "Import “\(m.name)”" : "\(looked)\(m.name)”")
        }
        // (Only now: a file that just came in had no id before.)
        if let bpm = new.bpm, m.kind == .audio, !p.media.allSatisfy({ $0.kind == .audio }) {
            // (Behind clips of the same files it would show all of them twice, so it takes their place.)
            let there = Timeline.lane(0, of: p.mainComp).contains { $0.media != nil && $0.kind.isVisual }
            said.append("To cut the videos to it\(there ? ", in place of the clips on the main lane" : ""): \(Show.call("cut_to_beat", ["project": .string(p.id), "music": data["media"] ?? .null, "beats": 4, "replace": there ? true : .null])) for a new shot every 4 beats (\(Show.seconds(240 / bpm)))")
        }
        if wantMarkers, new.beats?.isEmpty == false { said.append(marks > 0 ? "\(marks) beat markers are on the timeline: use times like \"beat 8\" or \"bar 3\"" : "No markers were set: “\(m.name)” isn't on the timeline yet") }
        var r = CommandResult(([said.isEmpty ? "\(name):" : "\(name): \(said.joined(separator: ". "))."] + lists).joined(separator: "\n"), data: .object(data))
        // (What was found out is no change of the video, and undo passes it by.)
        if marks == 0, !isNew { r.changed = false }
        return r
    }

    // MARK: Taking out, connecting again

    static func remove(_ call: Call) throws -> CommandResult {
        let withClips = try call.flag("clips") ?? false
        let (names, gone, old, new): ([String], [Clip], Project, Project) = try call.edit { p in
            let f = try call.finder(p), items = try f.media(call["media"] ?? .null), ids = Set(items.map(\.id)), old = p
            let users = p.comps.flatMap { c in c.clips.filter { $0.media.map(ids.contains) ?? false } }
            if !users.isEmpty, !withClips {
                let used = items.filter { m in users.contains { $0.media == m.id } }, idle = items.filter { m in !used.contains { $0.id == m.id } }.map(\.id).joined(separator: ", ")
                throw CommandError("\(Read.list(used.map(\.label))) \(used.count == 1 ? "is" : "are") used by \(Finder.some(users)). Delete those clips first, or send \"clips\": true to remove them too.\(idle.isEmpty ? "" : " To take out only what no clip uses: \(Show.call("remove_media", ["project": .string(p.id), "media": .string(idle)])).")")
            }
            // (What is locked stays, and with it its file.)
            for c in p.comps { if case let shut = c.clips.filter({ k in c.isLocked(k) && users.contains { $0.id == k.id } }), !shut.isEmpty { _ = try Finder(project: p, comp: c, open: call.open, call: call).unlocked(shut) } }
            for c in p.comps { Timeline.remove(Set(users.map(\.id)), comp: c.id, in: &p) }
            p.media.removeAll { ids.contains($0.id) }
            return ((items.map(\.label), users, old, p), "Remove \(items.count == 1 ? "“\(items[0].name)”" : "\(items.count) media items")")
        }
        for c in old.comps { Edits.tellMoved(c, new.comp(c.id), call) }
        return CommandResult("Took \(Read.list(names)) out of the project\(gone.isEmpty ? "" : ", with \(Finder.some(gone))"). The files are still on the disk.")
    }

    static func relink(_ call: Call) throws -> CommandResult {
        guard let path = try call.text("file") else { throw CommandError("“file” is the full path of the file.") }
        let there = try call.project(), named = (try? call.finder(there).media(call["media"] ?? .null)) ?? [], given = try call.engine.tools.probe(file(path, for: named, there, call))
        // (Asked before the file is copied: a copy can take the place of the one that was lost.)
        let gone = named.contains { Places.file($0, project: there.id) == nil }, new = try kept([given], call, replaces: true)[0]
        let text: String = try call.edit { p in
            let f = try call.finder(p), items = try f.media(call["media"] ?? .null)
            guard items.count == 1, let i = p.media.firstIndex(where: { $0.id == items[0].id }) else { throw CommandError("Relink one media item at a time.") }
            let old = p.media[i]
            guard old.kind == new.kind else { throw CommandError("\(old.label) is \(old.kind == .image ? "an image" : "\(old.kind.rawValue)"), and \(new.name) is \(new.kind.rawValue). It can only be swapped for the same kind of file.") }
            var m = old.playing(new)
            // (The number that a copy got behind its name is nobody's concern, and two of one name can't be told apart.)
            m.name = given.name == old.name || p.media.contains { $0.id != old.id && $0.path == new.path } ? old.name : new.name
            // (A file that is there again is a change, though the project says the same.)
            if m == old { call.didChange = call.didChange || gone; return (gone ? "\(old.label) plays \(m.path) again." : "Nothing to change: \(old.label) plays \(m.path) already.", "Relink “\(old.name)”") }
            p.media[i] = m
            let short = p.comps.flatMap(\.clips).filter { $0.media == m.id && m.duration > 0 && $0.sourceIn + $0.sourceDuration > m.duration + 0.05 }
            if !short.isEmpty { call.warn("The new file is shorter than \(Finder.some(short)) need\(short.count == 1 ? "s" : ""); the last frame will stand still there.") }
            return ("\(old.label) now plays \(m.path)\(m.name == old.name ? "" : " and is called “\(m.name)”").", "Relink “\(old.name)”")
        }
        return CommandResult(text)
    }

    /// Of a folder the file that is called like the old one, and of a name the one beside the other files or in the project. (Looked for in whatever
    /// folder this program was started from, the answer spoke of files that have nothing to do with it.)
    private static func file(_ w: String, for old: [MediaItem], _ p: Project, _ call: Call) throws -> String {
        let u = Tools.place(w)
        if let isFolder = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory {
            guard isFolder else { return w }
            let names = old.count == 1 ? [(old[0].place as NSString).lastPathComponent, "\(old[0].name).\((old[0].place as NSString).pathExtension)"] : []
            if let f = names.map(u.appendingPathComponent).first(where: { FileManager.default.fileExists(atPath: $0.path) }) { return f.path }
            throw CommandError("\(u.path) is a folder\(names.isEmpty ? "" : ", and there is no “\(names[0])” in it"). Send the full path of the file.")
        }
        guard !w.contains("/") else { return w }
        if let f = try beside(w, p, call) { return f }
        if case let m = try call.finder(p).item(w), m.count == 1, let f = Places.file(m[0], project: p.id) { return f.path }
        throw CommandError("“\(w)” is a name and not a place: send its full path, from the first / on, as you were given it.")
    }
}

/// How loud a piece of music is over time, in sections: where it is calm and where it hits.
struct Energy {
    struct Section { var start: Double; var end: Double; /// 0 quiet, 1 as loud as it gets
        var level: Double }
    let sections: [Section]
    /// Smoothed loudness, four values a second, 0…1.
    let curve: [Double]

    init(_ m: MediaItem, project: ID) throws { self.init(levels: try Waveforms.shared.load(m, project: project, keeps: false).levels.map(Double.init), rate: Waveform.rate) }

    init(levels: [Double], rate: Double) {
        let step = max(1, Int(rate / 4))
        func mean(_ v: [Double], _ a: Int, _ b: Int) -> Double {
            let part = v[max(0, a)..<min(v.count, b)]
            return part.isEmpty ? 0 : part.reduce(0, +) / Double(part.count)
        }
        let quarters: [Double] = stride(from: 0, to: levels.count, by: step).map { mean(levels, $0, $0 + step) }
        // Over about two seconds, so single hits don't count.
        let coarse: [Double] = quarters.indices.map { mean(quarters, $0 - 4, $0 + 5) }
        let sorted = coarse.sorted(), top = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        curve = coarse.map { top > 1e-5 ? min(1, $0 / top) : 0 }
        var out: [Section] = []
        for (i, v) in curve.enumerated() {
            let t = Double(i) / 4, l = v > 0.78 ? 1.0 : (v > 0.45 ? 0.6 : 0.25)
            if let last = out.last, last.level == l { out[out.count - 1].end = t + 0.25 } else { out.append(Section(start: t, end: t + 0.25, level: l)) }
        }
        // Short dips belong to what is around them.
        while out.count > 1, let i = out.indices.min(by: { out[$0].end - out[$0].start < out[$1].end - out[$1].start }), out[i].end - out[i].start < 3 {
            let j = i == 0 ? 1 : (i == out.count - 1 ? i - 1 : (out[i - 1].end - out[i - 1].start > out[i + 1].end - out[i + 1].start ? i - 1 : i + 1))
            out[j].start = min(out[j].start, out[i].start); out[j].end = max(out[j].end, out[i].end)
            out.remove(at: i)
            var k = 1
            while k < out.count { if out[k].level == out[k - 1].level { out[k - 1].end = out[k].end; out.remove(at: k) } else { k += 1 } }
        }
        sections = out
    }

    func level(at t: Double) -> Double { curve.isEmpty ? 0.6 : curve[Int(t * 4).clamped(0, curve.count - 1)] }

    /// "calm 0:00.00–0:14.00, loud 0:14.00–0:45.50"
    var text: String { sections.count < 2 ? (curve.contains { $0 > 0 } ? "about the same from start to end" : "silent") : sections.prefix(16).map { "\($0.level > 0.9 ? "loud" : ($0.level > 0.5 ? "medium" : "calm")) \(Show.span($0.start, $0.end))" }.joined(separator: ", ") }
    var json: JSON { .array(sections.prefix(40).map { ["start": .number($0.start), "end": .number($0.end), "level": .string($0.level > 0.9 ? "loud" : ($0.level > 0.5 ? "medium" : "calm"))] }) }
}
