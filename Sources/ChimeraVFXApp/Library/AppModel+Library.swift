import AppKit
import UniformTypeIdentifiers
import VFXCore
import VFXRender

// What only the library asks of the project: whole folders, files that moved, beats and cuts, looks.

extension AppModel {
    /// Puts files on the timeline one after another. Sound goes below the pictures.
    func place(media ids: [ID], _ how: Timeline.Placement) {
        let list = ids.compactMap { project?.item($0) }.map { clip(for: $0) }
        guard !list.isEmpty else { return }
        let name = list.count == 1 ? "Add \(list[0].name)" : "Add \(list.count) Clips", now = comp.snapToFrame(player.time)
        if how == .free { insert(list, at: .playhead, name: name); return }
        var made: Set<ID> = []
        edit(name) { p in
            // Where the next one goes, on each of the two lanes.
            var next: [Int: Double] = [:]
            for k in list {
                var n = k
                n.id = p.newID("c")
                n.lane = k.kind == .audio ? -1 : 0
                n.start = next[n.lane] ?? now
                let put = p.edit(compID) { Timeline.place(n, how, in: &$0) } ?? n
                next[n.lane] = put.end
                made.insert(put.id)
            }
        }
        select(made)
    }

    // MARK: Files and folders

    /// Files and everything in folders that can be imported, in the order Finder shows them.
    nonisolated static func readable(_ urls: [URL]) -> [URL] {
        let fm = FileManager.default
        func fits(_ u: URL) -> Bool {
            let e = u.pathExtension.lowercased()
            if !MediaProbe.extensions.isEmpty { return MediaProbe.extensions.contains(e) }
            guard let t = UTType(filenameExtension: e) else { return false }
            return t.conforms(to: .movie) || t.conforms(to: .image) || t.conforms(to: .audio)
        }
        var out: [URL] = []
        for u in urls {
            guard (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false else { out.append(u); continue }
            guard let walk = fm.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            let found = walk.compactMap { $0 as? URL }.filter(fits)
            out += found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return out
    }

    /// Imports files and folders, and shows them in the library.
    func bring(_ urls: [URL], _ s: LibraryState) {
        let looks = urls.filter { $0.pathExtension.lowercased() == "json" }
        if !looks.isEmpty { s.addLooks(looks) }
        let rest = urls.filter { $0.pathExtension.lowercased() != "json" }
        guard !rest.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let list = AppModel.readable(rest)
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                guard !list.isEmpty else { self.say("There are no videos, pictures or sounds in there."); return }
                self.panels.library = .media
                s.query = ""
                self.importFiles(list) { ids in s.show(files: ids) }
            } }
        }
    }

    func chooseMedia(_ s: LibraryState) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.message = "Choose videos, pictures, sound, or whole folders"
        p.prompt = "Import"
        p.allowedContentTypes = [.movie, .image, .audio, .folder]
        if p.runModal() == .OK { bring(p.urls, s) }
    }

    /// The person shows where a missing file is now. Others that are missing are looked for next to it.
    func locate(_ id: ID, _ s: LibraryState) {
        guard let m = project?.item(id) else { return }
        let p = NSOpenPanel()
        p.message = "Where is “\((m.path as NSString).lastPathComponent)” now?"
        p.prompt = "Use This File"
        if p.runModal() == .OK, let u = p.url { relink(id, to: u, s) }
    }

    func relink(_ id: ID, to u: URL, _ s: LibraryState) {
        guard let p = project else { return }
        let folder = u.deletingLastPathComponent(), fm = FileManager.default
        var moves: [ID: URL] = [id: u]
        for other in p.media where other.id != id && s.missing.contains(other.id) {
            let near = folder.appendingPathComponent((other.path as NSString).lastPathComponent)
            if fm.fileExists(atPath: near.path) { moves[other.id] = near }
        }
        swap(moves, "Locate Files", s) { n in n == 1 ? "Found it" : "Found it, and \(n - 1) more in the same folder" }
    }

    /// Another file in place of this one: clips that use it show the new one.
    func replace(_ id: ID, _ s: LibraryState) {
        let p = NSOpenPanel()
        p.message = "Clips that use the old file will show the new one."
        p.prompt = "Replace"
        p.allowedContentTypes = [.movie, .image, .audio]
        if p.runModal() == .OK, let u = p.url { swap([id: u], "Replace File", s) { _ in "Replaced" } }
    }

    private func swap(_ moves: [ID: URL], _ name: String, _ s: LibraryState, _ words: @escaping (Int) -> String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [ID: MediaItem] = [:], problem: String?
            for (id, u) in moves { do { found[id] = try MediaProbe.inspect(u) } catch { problem = "\(u.lastPathComponent): \(error.localizedDescription)" } }
            let items = found, failed = problem
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                if let failed { self.say(failed, bad: true) }
                guard !items.isEmpty else { return }
                self.edit(name) { p in
                    for i in p.media.indices {
                        guard var n = items[p.media[i].id] else { continue }
                        n.id = p.media[i].id
                        // A name someone gave it stays.
                        if name == "Locate Files" { n.name = p.media[i].name; n.notes = p.media[i].notes }
                        p.media[i] = n
                    }
                }
                s.lookAgain()
                self.say(words(items.count))
            } }
        }
    }

    // MARK: Beats and cuts

    /// The beat of a file, kept with it and marked on the timeline wherever it plays.
    func findBeats(_ id: ID, _ s: LibraryState) {
        find(id, "Finding beats", s, { try Analysis.beats($0, project: $1) }) { m, b in
            m.beats = b.beats
            m.bpm = b.bpm
            return (b.beats, .beat, b.beats.isEmpty ? "No clear beat in there" : "\(b.beats.count) beats at \(Int(b.bpm.rounded())) BPM")
        }
    }

    /// Where a video cuts to another shot.
    func findScenes(_ id: ID, _ s: LibraryState) {
        find(id, "Finding cuts", s, { try Analysis.scenes($0, project: $1) }) { m, cuts in
            m.scenes = cuts
            return (cuts, .marker, cuts.isEmpty ? "It is one single shot" : "\(cuts.count) cut\(cuts.count == 1 ? "" : "s") found")
        }
    }

    private func find<R: Sendable>(_ id: ID, _ word: String, _ s: LibraryState, _ work: @escaping @Sendable (MediaItem, ID) throws -> R, _ keep: @escaping (inout MediaItem, R) -> ([Double], Marker.Kind, String)) {
        guard let p = project, let m = p.item(id), s.busy[id] == nil else { return }
        s.busy[id] = word
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try work(m, p.id) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                s.busy[id] = nil
                guard let self, self.project?.id == p.id else { return }
                do {
                    let found = try r.get()
                    var words = ""
                    let comp = self.compID
                    self.edit(word.replacingOccurrences(of: "Finding", with: "Find").capitalized) { p in
                        guard let i = p.media.firstIndex(where: { $0.id == id }) else { return }
                        let (times, kind, say) = keep(&p.media[i], found)
                        words = say
                        let name = kind == .marker ? "Cut" : ""
                        var marks: [Marker] = []
                        guard let c = p.comp(comp) else { return }
                        for k in c.clips where k.media == id && k.speed > 0 && !k.reversed {
                            for t in times where t >= k.sourceIn - 1e-6 && t < k.sourceIn + k.sourceDuration - 1e-6 {
                                let at = c.snapToFrame(k.start + (t - k.sourceIn) / k.speed)
                                if !(c.markers + marks).contains(where: { abs($0.t - at) < c.frame * 0.51 && $0.kind == kind }) { marks.append(Marker(id: "", t: at, name: name, kind: kind)) }
                            }
                        }
                        for n in marks.indices { marks[n].id = p.newID("m") }
                        _ = p.edit(comp) { $0.markers = ($0.markers + marks).sorted { $0.t < $1.t } }
                        if !marks.isEmpty { words += ", marked on the timeline" }
                    }
                    self.say(words)
                } catch { self.say("\(m.name): \(error.localizedDescription)", bad: true) }
            } }
        }
    }

    // MARK: Looks

    /// The file of a look of one's own.
    func lookFile(_ l: Look) -> URL? {
        guard l.origin == .mine else { return nil }
        let folder = Places.home.appendingPathComponent("Looks", isDirectory: true)
        return ["\(l.id).json", "\(l.name).json"].map { folder.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

extension LibraryState {
    /// Selects files that were just added.
    func show(files ids: [ID]) {
        if let k = kind, ids.contains(where: { model.project?.item($0)?.kind != k }) { kind = nil }
        let list = ids
        // The grid gets the new cards first.
        DispatchQueue.main.async { [weak self] in self?.pick(list.map { "files/media:\($0)" }) }
    }

    func rename(_ c: Card, _ text: String) {
        switch c.item {
        case .media(let id): model.edit("Rename File") { p in if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].name = text } }
        case .look(let id):
            guard let l = LookStore.shared.find(id), l.name != text else { return }
            model.attempt {
                let new = try LookStore.shared.save(l.json, name: text)
                if new.id != l.id { try LookStore.shared.delete(l.id); replace(c.item, by: .look(new.id)) }
            }
            looksChanged()
        default: break
        }
    }

    // MARK: Looks

    /// Look files that were dropped or chosen.
    func addLooks(_ urls: [URL]) {
        var added: [Look] = [], problem: String?
        for u in urls {
            do {
                let json = try String(contentsOf: u, encoding: .utf8)
                added.append(try LookStore.shared.save(try ChimeraFX.validate(json), name: u.deletingPathExtension().lastPathComponent))
            } catch { problem = "\(u.lastPathComponent): \(error.localizedDescription)" }
        }
        if let problem { model.say(problem, bad: true) }
        guard let last = added.last else { return }
        looksChanged()
        model.panels.library = .looks
        query = ""
        if problem == nil { model.say(added.count == 1 ? "Added “\(last.name)” to your looks" : "Added \(added.count) looks") }
        DispatchQueue.main.async { [weak self] in self?.pick(["mine/look:\(last.id)"]) }
    }

    /// ChimeraFX Studio on the frame at the playhead. What it hands back is kept as one of the person's looks and put on the clip.
    func openStudio(_ look: Look?) {
        let m = model
        guard let p = m.project, let k = m.aimed.first(where: { $0.kind.isVisual }) else { m.say("Select a clip to grade first."); return }
        // Without the look it has now, so the new one starts from the footage.
        var bare = p
        _ = bare.edit(m.compID) { c in if let i = c.index(k.id) { c.clips[i].effects.removeAll { $0.type == ChimeraFX.effect } } }
        guard let c = bare.comp(m.compID), let clip = c.clip(k.id), let shot = Shot(clip, in: bare, comp: c, at: m.player.time) else { m.say("This clip has no picture to grade."); return }
        let engine = RenderEngine(media: m.media), size = Double(max(1, max(shot.width, c.width)))
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try engine.image(shot.project, comp: shot.comp, at: shot.time, scale: min(1, 1920 / size)).image }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                do {
                    StudioWindow.open(picture: try r.get(), look: look, name: look?.name ?? k.name) { [weak self] made in self?.keep(made, for: k.id) }
                } catch { m.say("\(error.localizedDescription)", bad: true) }
            } }
        }
    }

    private func keep(_ look: Look, for clip: ID) {
        model.attempt {
            let kept = try LookStore.shared.save(look.json, name: look.name)
            model.apply(look: kept, to: model.comp.clip(clip) == nil ? nil : [clip])
            note(.look(kept.id))
            looksChanged()
            pick(["mine/look:\(kept.id)"])
        }
    }

    func delete(_ look: Look) {
        let a = NSAlert()
        a.messageText = "Delete “\(look.name)”?"
        a.informativeText = "Clips that use it keep their grade. The look itself can't be brought back."
        a.addButton(withTitle: "Delete")
        a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        guard Saved.testing || a.runModal() == .alertFirstButtonReturn else { return }
        model.attempt { try LookStore.shared.delete(look.id) }
        looksChanged()
    }
}
