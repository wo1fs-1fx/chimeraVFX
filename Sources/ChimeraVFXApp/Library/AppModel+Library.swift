import AppKit
import UniformTypeIdentifiers
import VFXAgent
import VFXCore
import VFXRender

// What only the library asks of the project: whole folders, files that moved, beats and cuts, looks.

extension AppModel {
    /// Puts files on the timeline one after another. Sound goes below the pictures.
    func place(media ids: [ID], _ how: Timeline.Placement) {
        let list = ids.compactMap { project?.item($0) }.map { clip(for: $0) }
        guard !list.isEmpty else { return }
        let name = list.count == 1 ? "Add \(list[0].name)" : "Add \(list.count) Clips", now = comp.snapToFrame(now), before = revision
        // On to the end of what was put in, so that the next one goes after it. (Music under it all says nothing about where one goes on.)
        defer { if clips.contains(where: { $0.kind != .audio }), revision != before, let end = clips.map(\.end).max() { player.seek(end); timeline.reveal(end) } }
        if how == .free { insert(list, at: .playhead, name: name); return }
        if comp.lane(0).locked, list.contains(where: { $0.kind != .audio }) {
            say("The main lane is locked.", [.init(title: "Unlock", fits: { [weak self] in self?.comp.lane(0).locked ?? false }) { [weak self] in
                self?.editComp("Unlock Lane") { $0.lanes[0]?.locked = false }
            }])
            return
        }
        // Sound goes to the first lane below that is open.
        let below = (1...).lazy.map { -$0 }.first { !self.comp.lane($0).locked } ?? -1, e = comp.frame / 2
        // What is locked isn't cut, and nothing is put over it.
        let hit = how == .append ? [] : comp.clips.filter { k in
            guard k.locked, k.lane == 0 || k.lane == below, k.end > now + e else { return false }
            let long = list.reduce(0) { $0 + (($1.kind == .audio) == (k.lane == below) ? $1.duration : 0) }
            return long > 0 && k.start < (how == .overwrite ? now + long : now) - e
        }
        if !hit.isEmpty { _ = unlocked(hit); return }
        var made: Set<ID> = []
        edit(name) { p in
            // Where the next one goes, on each of the two lanes.
            var next: [Int: Double] = [:]
            for k in list {
                var n = k
                n.id = p.newID("c")
                n.lane = k.kind == .audio ? below : 0
                n.start = next[n.lane] ?? now
                // Right at the playhead, also in the middle of a clip: that one is cut in two, with what is linked to it and not locked.
                if how == .insert { Timeline.part(n.lane, at: n.start, comp: compID, in: &p) }
                // One that goes on after what is written over it is cut there first: then its other half has all it needs.
                if how == .overwrite, let c = p.comp(compID), case let t = n.start + max(c.frame, c.snapToFrame(n.duration)),
                   let under = c.clips.first(where: { $0.lane == n.lane && $0.start < n.start - e && $0.end > t + e }) { Timeline.blade(under.id, at: t, comp: compID, in: &p) }
                let put = p.edit(compID) { Timeline.place(n, how, in: &$0) } ?? n
                next[n.lane] = put.end
                made.insert(put.id)
            }
            Reframe.seat(made, compID, in: &p)
        }
        select(made)
        tellBars(made)
    }

    /// Goes to a clip that plays a file, and from there to the next one.
    func showUse(of id: ID) {
        let list = comp.clips.filter { $0.media == id }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        guard let k = list.firstIndex(where: { $0.id == lead }).map({ list[($0 + 1) % list.count] }) ?? list.first(where: { $0.start >= player.time - tolerance }) ?? list.first else {
            if let c = project?.comps.first(where: { $0.clips.contains { $0.media == id } }) { say("It is used in “\(c.name)”, not on this timeline.") }
            return
        }
        select(k.id)
        player.seek(k.start)
        timeline.reveal(k.start)
    }

    /// A tab of the library was chosen. One in which the search finds nothing shows all it has: whoever goes there has finished searching.
    func browse(_ t: PanelState.Library) {
        if let l = library, l.searching, l.hits[t] ?? 0 == 0 { l.query = "" }
        panels.library = t
        panels.showLibrary = true
    }

    /// Shows where something stands in the library.
    func browse(to i: LibraryItem, in t: PanelState.Library) {
        library?.query = ""
        browse(t)
        // (A library that was hidden all the time is made first.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let l = self?.library, let c = l.shelves.lazy.filter({ !["recent", "favorites"].contains($0.id) }).flatMap(\.cards).first(where: { $0.item.key == i.key }) else { return }
            l.show(cards: [c.id])
        }
    }

    // MARK: Files and folders

    /// Imports files and folders, and shows them in the library.
    func bring(_ urls: [URL]) {
        let looks = urls.filter(LibraryState.isLook), rest = urls.filter { !LibraryState.isLook($0) }
        if !looks.isEmpty { library?.addLooks(looks) }
        guard !rest.isEmpty else { return }
        panels.showLibrary = true
        panels.library = .media
        // The new files will be selected, and E or Q puts them on the timeline.
        library?.takeKeys()
        library?.query = ""
        importFiles(rest) { [weak self] ids in self?.library?.show(files: ids) }
    }

    func chooseFiles() { bring(Finder.choose("Choose videos, pictures, sound, or whole folders", "Import", AppModel.importable + [.folder] + Intake.captions, several: true)) }

    /// The person shows where a missing file is now. Others that are missing are looked for where they must be when it moved with them.
    func locate(_ id: ID) {
        guard let m = project?.item(id), let u = Finder.choose("Where is “\((m.path as NSString).lastPathComponent)” now?", "Use This File").first else { return }
        relink(id, to: u)
    }

    func relink(_ id: ID, to u: URL) {
        guard let p = project, let m = p.item(id) else { return }
        // The end of both paths that is the same moved as a whole: “/Volumes/Card/Rome/Day 1/a.mov” → “~/Movies/Rome/Day 1/a.mov”.
        let from = URL(fileURLWithPath: m.path).pathComponents, to = u.pathComponents
        let same = zip(from.reversed(), to.reversed()).prefix { $0 == $1 }.count, old = Array(from.dropLast(same)), new = to.dropLast(same)
        var moves: [ID: URL] = [id: u]
        for other in p.media where other.id != id && files.missing.contains(other.id) {
            let path = URL(fileURLWithPath: other.path).pathComponents
            let tries = [path.starts(with: old) ? Array(new + path.dropFirst(old.count)) : [], to.dropLast() + path.suffix(1)]
            moves[other.id] = tries.lazy.map { URL(fileURLWithPath: NSString.path(withComponents: $0)) }.first { FileManager.default.fileExists(atPath: $0.path) && MediaProbe.extensions.contains($0.pathExtension.lowercased()) }
        }
        swap(moves, "Locate Files") { n in n == 1 ? "Found it" : "Found it, and \(n - 1) more" }
    }

    /// Another file in place of this one: clips that use it show the new one.
    func replace(_ id: ID) {
        guard let u = Finder.choose("Clips that use the old file will show the new one.", "Replace", AppModel.importable).first else { return }
        swap([id: u], "Replace File") { _ in "Replaced" }
    }

    private func swap(_ moves: [ID: URL], _ name: String, _ words: @escaping (Int) -> String) {
        guard let project = project?.id else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [ID: MediaItem] = [:], problem: String?
            for (id, u) in moves { do { found[id] = try AppModel.item(from: u, for: project) } catch { problem = MediaWords.why(error, u) } }
            let items = found, failed = problem
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                // (The same ids are other files in another project.)
                guard let self, self.project?.id == project else { return }
                if let failed { self.say(failed, bad: true) }
                guard !items.isEmpty else { return }
                self.meanwhile { p in
                    for i in p.media.indices {
                        guard let n = items[p.media[i].id] else { continue }
                        p.media[i] = p.media[i].playing(n)
                        // (A name someone gave it stays when it is the same file.)
                        if name == "Replace File" { p.media[i].name = n.name; p.media[i].notes = nil }
                    }
                    return ((), name)
                }
                self.files.look(again: true)
                self.say(words(items.count))
            } }
        }
    }

    /// Takes files out of the project. Clips that use them go too, after a question.
    func remove(files ids: Set<ID>) {
        guard let p = project, !ids.isEmpty else { return }
        let clips = p.comps.reduce(0) { $0 + $1.clips.filter { k in k.media.map(ids.contains) ?? false }.count }
        func go() {
            edit(ids.count == 1 ? "Remove File" : "Remove \(ids.count) Files") { p in
                for c in p.comps {
                    let gone = Set(c.clips.filter { k in k.media.map(ids.contains) ?? false }.map(\.id))
                    if !gone.isEmpty { Timeline.remove(gone, comp: c.id, in: &p) }
                }
                p.media.removeAll { ids.contains($0.id) }
            }
        }
        if clips == 0 { go(); return }
        let one = ids.count == 1 ? ids.first.flatMap { p.item($0)?.name } : nil
        panels.question = Question(title: "Remove \(one.map { "“\($0)”" } ?? "\(ids.count) files") and the \(clips == 1 ? "clip that uses" : "\(clips) clips that use") \(ids.count == 1 ? "it" : "them")?",
                                   text: "Your files stay where they are on this Mac.", button: "Remove", danger: true) { go() }
    }

    // MARK: Beats and cuts

    /// The beats or the sound an effect waits for that the timeline doesn't have yet.
    func lacks(_ e: Effect) -> Set<EffectNeed> { project?.missing(e, in: comp) ?? [] }

    /// The files beats may be in, the likeliest first: music before voices and the sound of videos, long ones before short ones.
    private func songs(_ clips: [Clip]) -> [ID] {
        guard let p = project else { return [] }
        func place(_ id: ID) -> Double { p.item(id).map { ($0.kind == .audio && !($0.spoken ?? false) ? 1e6 : 0) + $0.duration } ?? 0 }
        return p.heardFiles(clips, in: comp).sorted { (place($0), $1) > (place($1), $0) }
    }
    var music: ID? { songs(comp.clips).first }

    /// Finds the beat of the music on the timeline: of several sounds it is the first one that has a clear beat. The selected clips' own come first.
    /// `then` happens once they are marked.
    func findBeats(selected: Bool = true, then: (@MainActor () -> Void)? = nil) {
        let mine = selected ? songs(clips) : [], list = (mine + songs(comp.clips).filter { !mine.contains($0) }).prefix(6).compactMap { project?.item($0) }
        guard let first = list.first, searching[first.id] == nil else { return }
        // (The file may not be in sight.)
        say("Listening to \(list.count == 1 ? "“\(first.name)”" : "the music")…", busy: true)
        findBeats(in: list, then: then)
    }
    func findBeats(_ id: ID, near bpm: Double? = nil) { if let m = project?.item(id) { findBeats(in: [m], near: bpm) } }

    /// The beats are kept with the file and marked wherever it plays. `bpm`: about how fast they should be counted.
    private func findBeats(in list: [MediaItem], near bpm: Double? = nil, then: (@MainActor () -> Void)? = nil) {
        guard let first = list.first else { return }
        let comp = compID
        find(first.id, "Finding beats", { try Analysis.music(list, project: $1, near: bpm) }) { [weak self] p, r in
            if r == nil, list.count == 1, let i = p.media.firstIndex(where: { $0.id == first.id }) { p.media[i].beats = []; p.media[i].bpm = nil }
            guard let (m, b) = r else { return (list.count == 1 ? "“\(first.name)” has no clear beat." : "Nothing on the timeline has a clear beat.", []) }
            if let i = p.media.firstIndex(where: { $0.id == m.id }) { p.media[i].beats = b.beats; p.media[i].bpm = b.bpm }
            let n = Timeline.markBeats(b.beats, bars: b.bars, of: m.id, in: &p)
            if n > 0, let then { DispatchQueue.main.async { MainActor.assumeIsolated(then) } }
            // Songs can be counted twice as fast, or half as fast: which one is meant, only the person knows.
            let other = [("Half as Many", b.bpm / 2), ("Twice as Many", b.bpm * 2)].filter { (45...240).contains($0.1) }
            let cuts = n > 0 && p.comp(comp)?.clips.filter { $0.lane == 0 }.count ?? 0 > 1 ? [Toast.Button(title: "Fit Cuts to Them") { [weak self] in self?.fitCuts() }] : []
            return ("\(b.beats.count) beats at \(Int(b.bpm.rounded())) BPM\(list.count == 1 ? "" : " in “\(m.name)”")\(n > 0 ? ", marked on the timeline" : "")", cuts + other.map { name, bpm in .init(title: name) { [weak self] in self?.findBeats(m.id, near: bpm) } })
        }
    }

    /// Where a video cuts to another shot.
    func findScenes(_ id: ID) {
        let comp = compID
        if let m = project?.item(id), searching[id] == nil { say("Looking through “\(m.name)”…", busy: true) }
        find(id, "Finding cuts", { try Analysis.scenes($0, project: $1) }) { p, cuts in
            if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].scenes = cuts }
            guard let c = p.comp(comp) else { return ("", []) }
            var marks: [Marker] = []
            for k in c.clips where k.media == id && k.speed > 0 && !k.reversed && k.props["timeRemap"]?.keys.isEmpty ?? true {
                for t in cuts where t >= k.sourceIn - 1e-6 && t < k.sourceIn + k.sourceDuration - 1e-6 {
                    let at = c.snapToFrame(k.start + (t - k.sourceIn) / k.speed)
                    if !(c.markers + marks).contains(where: { abs($0.t - at) < c.frame * 0.51 && $0.kind == .marker }) { marks.append(Marker(id: p.newID("m"), t: at, name: "Cut", kind: .marker)) }
                }
            }
            _ = p.edit(comp) { $0.markers = ($0.markers + marks).sorted { $0.t < $1.t } }
            return (cuts.isEmpty ? "It is one single shot" : "\(cuts.count) cut\(cuts.count == 1 ? "" : "s") found\(marks.isEmpty ? "" : ", marked on the timeline")", [])
        }
    }

    private func find<R: Sendable>(_ id: ID, _ word: String, _ work: @escaping @Sendable (MediaItem, ID) throws -> R, _ keep: @escaping (inout Project, R) -> (String, [Toast.Button])) {
        guard let p = project, let m = p.item(id), searching[id] == nil else { return }
        searching[id] = word
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try work(m, p.id) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.searching[id] = nil
                if self.toast?.busy ?? false { self.endToast() }
                guard self.project?.id == p.id else { return }
                do {
                    let found = try r.get()
                    guard let (words, buttons) = self.edit(word.replacingOccurrences(of: "Finding", with: "Find").capitalized, { keep(&$0, found) }) else { return }
                    self.say(words, buttons)
                } catch { self.say("\(m.name): \(error.localizedDescription)", bad: true) }
            } }
        }
    }
}

extension LibraryState {
    /// Selects files that were just added.
    func show(files ids: [ID]) {
        if let k = kind, ids.contains(where: { model.project?.item($0)?.kind != k }) { kind = nil }
        show(cards: ids.map { "files/media:\($0)" }, fresh: true)
    }
    func show(cards list: [String], fresh: Bool = false) {
        // The grid gets the new cards first, and the strip below its room.
        DispatchQueue.main.async { [weak self] in
            self?.pick(list, fresh: fresh)
            DispatchQueue.main.async { if let first = list.first { self?.reveal(first) } }
        }
    }

    func rename(_ c: Card, _ text: String) {
        switch c.item {
        case .media(let id): model.edit("Rename File") { p in if let i = p.media.firstIndex(where: { $0.id == id }) { p.media[i].name = text } }
        case .look(let id):
            guard c.name != text else { return }
            model.attempt { replace(c.item, by: .look(try LookStore.shared.rename(id, to: text).id)) }
        case .stack(let id):
            guard c.name != text else { return }
            model.attempt { replace(c.item, by: .stack(try CustomStacks.rename(id, to: text))) }
        default: break
        }
    }

    // MARK: Looks

    static func isLook(_ u: URL) -> Bool { ["json", "cfxlook", "cfxlooks", "gfxrlook", "cube"].contains(u.pathExtension.lowercased()) }

    /// Look files and LUTs that were dropped or chosen. They are read aside: a large LUT takes seconds.
    func addLooks(_ urls: [URL]) {
        model.say(urls.count == 1 ? "Reading “\(urls[0].lastPathComponent)”…" : "Reading \(urls.count) looks…", busy: true)
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> ([Look], [String]) in
                var added: [Look] = [], problems: [String] = []
                for u in urls {
                    do { added += try LookStore.shared.add(u) } catch {
                        let why = "\(error)".replacingOccurrences(of: u.path + ": ", with: "").replacingOccurrences(of: u.path, with: u.lastPathComponent)
                        problems.append("“\(u.lastPathComponent)” could not be added: \(why)")
                    }
                }
                return (added, problems)
            }.value
            show(added: r.0, problems: r.1)
        }
    }

    private func show(added: [Look], problems: [String]) {
        let news = added.isEmpty ? nil : (added.count == 1 ? "Added “\(added[0].name)” to your looks" : "Added \(added.count) looks")
        let trouble = problems.count > 1 ? "\(problems.count) files could not be added" : problems.first
        model.say([news, trouble].compactMap { $0 }.joined(separator: ". "), bad: added.isEmpty)
        guard let last = added.last else { return }
        model.panels.library = .looks
        query = ""
        show(look: last)
    }

    private func show(look l: Look) {
        // Now: its card has to be there when it is selected.
        storesChanged()
        let id = "\(Catalog.shelf(of: l))/look:\(l.id)"
        DispatchQueue.main.async { [weak self] in
            self?.pick([id])
            DispatchQueue.main.async { self?.reveal(id) }
        }
    }

    /// ChimeraFX Studio on the frame at the playhead. Its Apply puts the look on the clip, its Save keeps it in My Looks.
    func openStudio(_ look: Look?) {
        let m = model
        guard let project = m.project?.id, let k = m.aimed.first(where: { $0.kind.isVisual }) else { m.say("Select a clip to grade first."); return }
        let comp = m.compID
        Task {
            do {
                guard let picture = try await footage(k.id, comp, project) else { m.say("This clip has no picture to grade."); return }
                StudioWindow.open(picture: picture, look: look?.json, name: k.title, key: k.id, frame: { [weak self] in try? await self?.footage(k.id, comp, project) }) {
                    try m.take(look: $0, for: k, in: comp, of: project)
                }
            } catch { m.say("\(error)", bad: true) }
        }
    }

    /// A clip at the playhead without the look it has, so a new one starts from the footage. nil when it is gone or has no picture.
    private func footage(_ id: ID, _ comp: ID, _ project: ID) async throws -> CGImage? {
        guard let p = model.project, p.id == project, let c = p.comp(comp), let k = c.clip(id), let shot = OwnShot(k.ungraded, in: p, comp: c, at: model.player.time) else { return nil }
        let engine = RenderEngine(media: model.media), size = Double(max(1, max(shot.width, c.width)))
        return try await Task.detached(priority: .userInitiated) { try engine.image(shot.project, comp: shot.comp, at: shot.time, scale: min(1, 1920 / size)).image }.value
    }

    func delete(_ look: Look) {
        model.panels.question = Question(title: "Delete “\(look.name)”?", text: "Clips that use it keep their grade. The file goes to the Trash.", button: "Delete Look", danger: true) { [weak self] in
            self?.model.attempt { try LookStore.shared.delete(look.id) }
        }
    }

    // MARK: One's own effects

    func delete(_ def: EffectDef) {
        let word = def.kind == .generator ? (Adding.filling.contains(def.id) ? "Background" : "Overlay") : def.kind == .transition ? "Transition" : "Effect"
        model.panels.question = Question(title: "Delete “\(def.name)”?", text: "Clips that use it lose it when the app is started again. The file goes to the Trash.", button: "Delete \(word)", danger: true) { [weak self] in
            self?.model.attempt { try CustomEffects.delete(def.id) }
        }
    }
}
