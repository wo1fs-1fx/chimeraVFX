import AppKit
import Foundation
import UniformTypeIdentifiers
import VFXAgent
import VFXCore
import VFXRender

// Bringing things in: files, library items, new text and shapes, copy and paste.

/// Where something from the library lands.
enum Place: Hashable, Sendable {
    /// At the playhead, where there is room.
    case playhead
    /// On a clip.
    case clip(ID)
    /// At a time on a lane of the timeline.
    case lane(Int, Double, Timeline.Placement)
    /// At one end of a clip (transitions).
    case edge(TransitionRef)
    /// At a point of the picture (from the middle, composition pixels), at the playhead.
    case picture(Vec2)

    var clip: ID? { if case .clip(let id) = self { return id }; return nil }
}

extension AppModel {
    // MARK: Library items

    /// Puts a library item where it belongs. This is what dropping, double-clicking and the menus do.
    func use(_ item: LibraryItem, at place: Place = .playhead) {
        switch item {
        case .media(let id) where project?.item(id) != nil && place.clip != nil: replace(with: id, in: comp.clips.filter { $0.id == place.clip })
        case .media, .generator:
            guard let list = clips(for: item), let k = list.first else { return }
            insert(placed(list, place), at: place, name: "Add \(k.name)")
        case .effect(let type, let preset):
            aim(at: place)
            addEffect(type, preset: preset)
        case .stack(let id):
            guard let s = PresetRegistry.shared.stack(id) else { return }
            aim(at: place)
            add(stack: s)
        case .look(let id):
            guard let look = LookStore.shared.find(id) else { return }
            aim(at: place)
            apply(look: look)
        case .transition(let type, let preset):
            let at: [TransitionRef]
            switch place {
            case .edge(let r): at = [r]
            case .clip(let id): at = [TransitionRef(id, atStart: true)]
            default: at = transitionPlaces
            }
            if at.isEmpty { say("Add clips first: a transition goes between two of them, or at the start or end of one.") } else { addTransition(type, preset: preset, at: at) }
        case .title(let id):
            guard let t = PresetRegistry.shared.title(id) else { return }
            // Whoever adds words wants to write them. (Those that are put on a lane may lie far from the playhead.)
            if case .playhead = place { player.pause() }
            addTitle(t, at: place)
            if case .playhead = place { writeTitle() }
        case .motion(let id):
            guard let m = PresetRegistry.shared.motion(id) else { return }
            aim(at: place)
            apply(motion: m)
        case .element(let kind):
            var k = element(kind)
            if case .picture(let p) = place { k.props["position"] = Prop(.point(p)) }
            insert([k], at: place, name: "Add \(k.name)")
            if case .playhead = place, clip?.kind == .text { viewer.typing = clip?.id }
        }
    }

    /// The words of a new title come next: in the inspector, which has a field for each of its lines, or on the picture when that is hidden.
    func writeTitle() {
        guard let k = clip, k.kind == .text else { return }
        if panels.showInspector { panels.writes = true } else { viewer.typing = k.id }
    }

    /// What is dropped on a clip is for that one, and the inspector shows it. On one of the selected clips it is for all of them.
    private func aim(at place: Place) { if case .clip(let c) = place, !selection.contains(c) { select(c) } }

    /// The clips a library item becomes, for showing where they will land while it is dragged. nil for things that go on clips.
    func clips(for item: LibraryItem) -> [Clip]? {
        switch item {
        case .media(let id): return project?.item(id).map { [clip(for: $0)] }
        case .element(let kind): return [element(kind)]
        case .title(let id): return PresetRegistry.shared.title(id).map { t in t.build(t.fields.map(\.example), .init(comp: comp, start: 0, duration: t.duration)) }
        case .generator(let type, let preset):
            guard let def = EffectRegistry.shared[type] else { return nil }
            var k = Clip(id: "1", kind: .solid, name: def.name, lane: 1, duration: 5)
            k.props["color"] = Prop(.color(.clear))
            let values = def.presets.first { $0.id == preset || $0.name == preset }?.values ?? [:]
            k.effects = [Effect(id: "e", type: type, params: values.mapValues { Prop($0) })]
            return [k]
        case .effect, .transition, .motion, .stack, .look: return nil
        }
    }

    /// Dropped on the picture, clips lie where they were dropped. The first picture of a project is its footage and fills the frame.
    private func placed(_ list: [Clip], _ place: Place) -> [Clip] {
        guard case .picture(let p) = place, comp.clips.contains(where: { $0.lane == 0 }) else { return list }
        return list.map { $0.shifted(p) }
    }

    /// Puts all the effects of a stack on clips, in one step.
    private func add(stack s: EffectStack) {
        let list = changeable(aimed.filter { $0.kind.isVisual }, hint: "Select a clip first.")
        guard !list.isEmpty else { return }
        var made: [ID] = []
        edit("Add \(s.name)") { p in
            for k in list {
                let new = s.effects.filter { EffectRegistry.shared[$0.type] != nil }.map { Effect(id: p.newID("e"), type: $0.type, params: $0.params.mapValues { Prop($0) }) }
                made += new.map(\.id)
                _ = p.edit(compID) { c in if let i = c.index(k.id) { c.clips[i].add(new) } }
            }
        }
        if selection.isEmpty, let k = list.first { select(k.id) }
        effect = clip?.effects.first { made.contains($0.id) }?.id
        visit(list)
    }

    /// A look is for pictures: words and shapes that are selected along with them keep their colors.
    static func graded(_ some: [Clip]) -> [Clip] {
        let filmed = some.filter { $0.kind != .text && $0.kind != .shape }
        return filmed.isEmpty ? some : filmed
    }

    /// Puts a ChimeraFX look on clips, or replaces the one they have.
    func apply(look: Look, to ids: [ID]? = nil) {
        let list = changeable(AppModel.graded((ids?.compactMap { comp.clip($0) } ?? aimed).filter(\.kind.isVisual)), hint: "Select a clip to grade first.")
        guard !list.isEmpty else { return }
        let v = Prop(.text(look.json))
        edit("Look: \(look.name)") { p in
            for k in list {
                if let e = k.effects.first(where: { $0.type == ChimeraFX.effect }) {
                    _ = p.edit(compID) { c in if let i = c.index(k.id), let j = c.clips[i].effects.firstIndex(where: { $0.id == e.id }) { c.clips[i].effects[j].params["look"] = v; c.clips[i].effects[j].enabled = true } }
                } else {
                    let e = Effect(id: p.newID("e"), type: ChimeraFX.effect, params: ["look": v])
                    _ = p.edit(compID) { c in if let i = c.index(k.id) { c.clips[i].add([e]) } }
                }
            }
        }
        if selection.isEmpty, let k = list.first { select(k.id) }
        // Its strength is what people change next.
        effect = clip?.effects.first { $0.type == ChimeraFX.effect }?.id
        visit(list)
    }

    func apply(motion m: MotionPreset, duration: Double? = nil, amount: Double = 1) {
        let list = changeable(aimed.filter { m.kinds.contains($0.kind) }, hint: aimed.isEmpty ? "Select a clip to animate first." : "“\(m.name)” doesn’t work on this kind of clip.")
        guard !list.isEmpty else { return }
        let e = evaluator, now = player.time
        editComp("\(m.name) Motion") { c in
            for k in list {
                guard let i = c.index(k.id) else { continue }
                let t = (now - k.start).clamped(0, k.duration)
                let size = Stage.size(k, e, at: t) ?? c.size
                m.apply(&c.clips[i], .init(comp: c, size: size, duration: duration ?? m.duration, amount: amount, at: t))
            }
        }
        if selection.isEmpty, let k = list.first { select(k.id) }
        visit(list)
        if let lacks = project?.missing(m.needs, in: comp), !lacks.isEmpty { say(EffectNeed.tell(lacks)) }
    }

    func addTitle(_ t: TitlePreset, texts: [String]? = nil, at place: Place = .playhead) {
        var start = comp.snapToFrame(now), lane = 1
        if case .lane(let l, let at, _) = place { start = at; lane = max(1, l) }
        var clips = inOnePiece(t.build(texts ?? t.fields.map(\.example), .init(comp: comp, start: start, duration: t.duration)), from: lane)
        if case .picture(let p) = place { clips = clips.map { $0.shifted(p) } }
        insertCopies(clips, name: "Add \(t.name)", linked: clips.count > 1)
        // It comes on slowly, and at its start there would be nothing to see of it.
        if !player.playing, let from = clips.map(\.start).min() { player.seek(from + t.duration / 2) }
    }

    /// The clips of a title, made for lane 1 and up, on the lowest lanes from `lane` on where they have room together.
    func inOnePiece(_ made: [Clip], from lane: Int) -> [Clip] {
        let c = comp, high = made.map(\.lane).max() ?? 1, start = made.map(\.start).min() ?? 0, end = made.map(\.end).max() ?? 0
        var l = lane
        while (l..<(l + high)).contains(where: { !Timeline.isFree($0, start, end, in: c) || c.lane($0).locked || c.lane($0).hidden }) { l += 1 }
        return made.map { k in var n = k; n.lane += l - 1; return n }
    }

    /// A new text, shape or helper clip, ready to be placed.
    func element(_ kind: String) -> Clip {
        let u = comp.unit, length = Saved.number("titleLength", 4)
        switch kind {
        case "text":
            var k = Clip(id: "1", kind: .text, name: "Text", lane: 1, duration: length)
            k.props = ["text": Prop(.text("Your Text")), "size": Prop(.number((110 * u).rounded()))]
            return k
        case "solid": return Clip(id: "1", kind: .solid, name: "Solid", lane: 1, duration: length)
        case "adjustment": return Clip(id: "1", kind: .adjustment, name: "Adjustment", lane: 1, duration: length)
        case "null": return Clip(id: "1", kind: .null, name: "Null", lane: 1, duration: length)
        default:
            let o = ClipProps.shapes.first { $0.id == kind } ?? ClipProps.shapes[0]
            var k = Clip(id: "1", kind: .shape, name: o.name, lane: 1, duration: length)
            k.props = ClipProps.newShape(o.id, unit: u)
            return k
        }
    }

    /// A clip that plays a media item: what is marked of it, or all.
    func clip(for m: MediaItem) -> Clip {
        let kind: ClipKind = m.kind == .video ? .video : (m.kind == .image ? .image : .audio), part = part(of: m), long = part.upperBound - part.lowerBound
        var k = Clip(id: "1", kind: kind, name: m.name, lane: kind == .audio ? -1 : 1, duration: long > 0 ? long : Saved.number("pictureLength", 4))
        k.media = m.id
        k.sourceIn = part.lowerBound
        return k
    }

    /// Places new clips one after another. They get ids of their own, are selected afterwards, and the viewer shows them.
    func insert(_ list: [Clip], at place: Place, name: String, gesture: String? = nil) {
        select(Set(edit(name, gesture: gesture) { add(list, at: place, in: &$0) } ?? []))
        visit(clips.filter { $0.kind.isVisual })
        tellBars(selection)
    }

    private func add(_ list: [Clip], at place: Place, in p: inout Project) -> [ID] {
        let new = list.map { k in
            var n = k
            n.id = p.newID("c")
            for i in n.effects.indices { n.effects[i].id = p.newID("e") }
            return n
        }
        let made = (p.edit(compID) { lineUp(new, at: place, in: &$0) } ?? []).map(\.id)
        Reframe.seat(Set(made), compID, in: &p)
        return made
    }

    /// Puts clips one after another where a drop says, or where commands act, and gives them back as they lie then. The timeline does the
    /// same on a copy, to show where they will be.
    func lineUp(_ list: [Clip], at place: Place, in c: inout Comp) -> [Clip] {
        var t = c.snapToFrame(now), lane: Int?, how = Timeline.Placement.free
        // The first picture of a project starts the main lane; later ones lie over it at the playhead.
        let empty = !c.clips.contains { $0.lane == 0 }
        if case .lane(let l, let at, let h) = place { lane = l; t = at; how = h }
        // Several stay side by side, on the first lane with room for all of them: one for what is seen, one for what is heard.
        let start = t, end = t + list.reduce(0) { $0 + c.snapToFrame($1.duration) }
        var side: [Bool: Int] = [:]
        return list.map { k in
            var n = k
            if [.shape, .solid, .null, .adjustment].contains(n.kind) { n.name = c.freeName(n.name) }
            n.start = t
            if let lane { n.lane = lane } else if empty && (k.kind == .video || k.kind == .image || k.kind == .comp || k.kind == .solid) { n.lane = 0; how = .append }
            // Sound lies below the main lane, wherever it is dropped.
            let sound = n.lane >= 0 && n.kind == .audio
            if sound { n.lane = -1 }
            if how == .free || sound, n.lane != 0 || !c.magnetic {
                let below = n.lane < 0
                n.lane = side[below] ?? Timeline.freeLane(from: n.lane, start, end, in: c, down: below)
                side[below] = n.lane
            }
            let put = Timeline.place(n, sound ? .free : how, in: &c)
            t = put.end
            return put
        }
    }

    /// Adds clips as they are, with new ids; links between them (parents, mattes) are kept. `from` is the project they were copied in.
    /// With a `gesture`, what follows (moving the copies) is part of the same undo step. `above`: over the originals, which stay where they
    /// are. (The magnetic main lane would make room for a copy.) `splits`: right where they are to go, also in the middle of a main clip.
    func insertCopies(_ list: [Clip], comps: [Comp] = [], media: [MediaItem] = [], from: ID? = nil, name: String, linked: Bool = false, gesture: String? = nil, above: Bool = false, splits: Bool = false) {
        guard let here = project?.id else { return }
        let list = above && list.contains { $0.lane == 0 } ? list.map { var k = $0; if k.lane >= 0 { k.lane += 1 }; return k } : list
        // The ids of another project mean other things here.
        let other = from == here ? nil : from
        let media = other.map { o in media.map { adopted($0, from: o) } } ?? media
        var made: [ID] = [], loops = false
        edit(name, gesture: gesture) { p in
            let before = p
            var files: [ID: ID] = [:], inner: [ID: ID] = [:]
            for m in media where other != nil || p.item(m.id) == nil {
                if let same = p.media.first(where: { $0.path == m.path }) { files[m.id] = same.id; continue }
                var n = m
                n.id = p.newID("m"); files[m.id] = n.id
                p.media.append(n)
            }
            let new = comps.filter { other != nil || p.comp($0.id) == nil }
            for c in new { inner[c.id] = p.newID("comp") }
            for c in new {
                var n = c
                n.id = inner[c.id]!
                n.clips = p.renewed(c.clips, files: files, comps: inner)
                for i in n.markers.indices { n.markers[i].id = p.newID("m") }
                p.comps.append(n)
            }
            // A composition can't play inside itself.
            let fit = list.filter { k in !(k.comp.map { p.comp(inner[$0] ?? $0, contains: compID) } ?? false) }
            loops = fit.count < list.count
            if fit.isEmpty { p = before; return }
            var clips = p.renewed(fit, files: files, comps: inner, beside: other == nil ? p.comp(compID)?.clips ?? [] : [])
            if linked { let l = p.newID("l"); for i in clips.indices { clips[i].link = l } }
            if splits, comp.magnetic, !comp.lane(0).locked, let t = clips.filter({ $0.lane == 0 }).map(\.start).min() { Timeline.part(0, at: t, comp: compID, in: &p) }
            made = p.edit(compID) { Timeline.place(clips, in: &$0).map(\.id) } ?? []
        }
        if loops { say("A composition can’t play inside itself.") }
        // (Of a title its words lead: the inspector shows them to be typed. Its lowest clip is often a line or a box.)
        if !made.isEmpty { select(Set(made), lead: linked ? made.first { comp.clip($0)?.kind == .text } : nil) }
    }

    /// A file of another project for this one. What lies in the other project's own folder is copied: it goes when that project goes.
    private func adopted(_ m: MediaItem, from other: ID) -> MediaItem {
        guard let here = project?.id, let u = Places.file(m, project: other), Places.path(u, project: other).hasPrefix("asset:") else { return m }
        var n = m
        n.path = u.path
        attempt { n.path = Places.path(try AppModel.copied(u, to: here), project: here) }
        return n
    }

    /// Copies a file into a project's own folder, once.
    private nonisolated static func copied(_ u: URL, to project: ID) throws -> URL {
        let fm = FileManager.default, own = Places.assets(project), name = u.deletingPathExtension().lastPathComponent
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        var to = own.appendingPathComponent(u.lastPathComponent), i = 2
        while fm.fileExists(atPath: to.path), !fm.contentsEqual(atPath: u.path, andPath: to.path) { to = own.appendingPathComponent("\(name) \(i)").appendingPathExtension(u.pathExtension); i += 1 }
        if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: u, to: to) }
        return to
    }

    /// The file itself, or a copy that stays: what lies in the system's folder for temporary things is gone in a moment (a screenshot
    /// dragged in from its thumbnail, a picture out of a mail).
    nonisolated static func kept(_ u: URL, in project: ID) throws -> URL {
        let path = u.standardized.path
        return path.contains("/var/folders/") && Places.path(u, project: project) == path ? try copied(u, to: project) : u
    }

    /// Looks at a file for a project. A copy that stays is only made of what can be used, and is then what the project knows.
    nonisolated static func item(from u: URL, for project: ID) throws -> MediaItem {
        var m = try MediaProbe.inspect(u)
        let own = try copying.sync { try kept(u, in: project) }
        if own != u { m = try MediaProbe.inspect(own) }
        m.path = Places.path(own, project: project)
        return m
    }
    /// One copy after another: each looks for a name that is free.
    private nonisolated static let copying = DispatchQueue(label: "vfx.copying", qos: .userInitiated)

    // MARK: Files

    /// Adds files, and those in folders, to the project in the background, then hands over their ids. What is already in it isn't added twice.
    /// What `also` does with them belongs to the same undo step, which can have a name of its own.
    func importFiles(_ all: [URL], step: String? = nil, then done: (([ID]) -> Void)? = nil, also: ((inout Project, [ID]) -> Void)? = nil) {
        // Subtitles know their own times.
        if let c = Intake.captions(in: all) { writeCaptions(from: c) }
        let urls = all.filter { !Intake.isCaptions($0) }
        guard let home = project, !urls.isEmpty else { return }
        importing += urls.count
        DispatchQueue.global(qos: .userInitiated).async {
            let less = { @Sendable (n: Int) in DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.importing -= n } } }
            // The count goes down with every file. The last one goes when they are all in the project.
            let looked = Intake(urls, for: home.id, begin: { less(urls.count - $0) }, one: { less(1) }), items = looked.found
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.importing -= min(1, looked.files.count)
                guard self.project?.id == home.id else { return self.say("“\(home.name)” was closed before its files were ready.", bad: true) }
                let ids: [ID] = items.isEmpty ? [] : self.meanwhile { p in
                    let ids = items.map { m -> ID in
                        if let old = p.media.first(where: { $0.path == m.path }) { return old.id }
                        var n = m
                        n.id = p.newID("m")
                        p.media.append(n)
                        return n.id
                    }
                    also?(&p, ids)
                    return (ids, step ?? (items.count == 1 ? "Import \(items[0].name)" : "Import \(items.count) Files"))
                } ?? []
                if !ids.isEmpty { done?(ids) }
                self.tell(looked)
                if !looked.foreign.isEmpty { self.offerToConvert(looked.foreign) { [weak self] in self?.importFiles($0, step: also == nil ? nil : AppModel.adding($0), then: done, also: also) } }
            } }
        }
    }

    /// What the step is called that puts files on the timeline.
    private static func adding(_ files: [URL]) -> String { files.count == 1 ? "Add \(files[0].deletingPathExtension().lastPathComponent)" : "Add \(files.count) Clips" }

    /// Files dropped on the timeline or the picture: imported and placed, as one step.
    func place(files: [URL], at place: Place) {
        let there = compID
        var made: [ID] = []
        importFiles(files, step: AppModel.adding(files)) { [weak self] _ in
            guard let self else { return }
            if made.isEmpty { self.say("The files are in the library now, but not on the timeline: it shows another composition.") }
            // (Someone who is dragging or typing goes on with that.)
            if !made.isEmpty, self.gesture == nil { self.select(Set(made)); self.visit(self.clips.filter { $0.kind.isVisual }) }
            self.tellBars(Set(made))
        } also: { [weak self] p, ids in
            guard let self, self.compID == there else { return }
            made = self.add(self.placed(ids.compactMap { p.item($0) }.map { self.clip(for: $0) }, place), at: place, in: &p)
        }
    }

    /// What can be chosen for import: what macOS knows, and what can be converted. (It has no name of its own for some of those, like MKV.)
    static let importable: [UTType] = [.movie, .image, .audio, .pdf] + MediaProbe.convertible.sorted().compactMap { UTType(filenameExtension: $0) }

    // MARK: Copy and paste

    struct Clippings: Codable {
        var clips: [Clip]; var media: [MediaItem]; var comps: [Comp]
        /// Where they were copied.
        var project: ID?
    }
    /// Keyframes that were copied, property by property.
    struct KeyClippings: Codable {
        struct Row: Codable {
            var id: String
            /// The type of the effect they are of, or which mask of its clip.
            var effect: String?, mask: Int?
            /// Which of the copied clips, from first to last.
            var clip: Int?
            /// When the first of all of them was, in its own clip.
            var at: Double?
            var keys: [Keyframe]
            /// Each number has eases of its own: they don't run along a path.
            var split: Bool?
        }
        var rows: [Row]
    }
    static let clipType = NSPasteboard.PasteboardType("engineering.chimera.vfx.clips")
    static let keyType = NSPasteboard.PasteboardType("engineering.chimera.vfx.keys")
    /// The clipboard. Test runs have one of their own, so they leave the person's alone.
    static let clipboard = Saved.testing ? NSPasteboard(name: .init("vfx.driver.clipboard.\(getpid())")) : NSPasteboard.general

    func copy() {
        let b = AppModel.clipboard
        if !keys.isEmpty {
            let c = comp, from = Set(keys.map(\.prop.clip)), owners = AppModel.inOrder(c.clips.filter { from.contains($0.id) })
            let first = keys.compactMap { k in c.clip(k.prop.clip).map { $0.start + k.t } }.min() ?? 0
            let rows = keyGroups.compactMap { g -> KeyClippings.Row? in
                guard let n = owners.firstIndex(where: { $0.id == g.prop.clip }) else { return nil }
                let k = owners[n], p = k.prop(g.prop)
                var row = KeyClippings.Row(id: g.prop.id, clip: n, at: first - k.start, keys: g.indexes.map { var x = p.keys[$0]; x.t += k.start - first; return x }, split: !k.followsPath(g.prop))
                if case .effect(let e) = g.prop.owner { row.effect = k.effect(e)?.type }
                if case .mask(let m) = g.prop.owner { row.mask = k.masks.firstIndex { $0.id == m } }
                return row
            }
            b.clearContents()
            if let d = try? JSONEncoder().encode(KeyClippings(rows: rows)) { b.setData(d, forType: AppModel.keyType) }
            say("Copied \(keys.count) keyframe\(keys.count == 1 ? "" : "s")")
            return
        }
        guard !clips.isEmpty, let p = project else { return }
        // Nested compositions come along, with everything in them.
        var comps: [Comp] = [], todo = clips.compactMap(\.comp)
        while let id = todo.popLast() { if let c = p.comp(id), !comps.contains(where: { $0.id == id }) { comps.append(c); todo += c.clips.compactMap(\.comp) } }
        let used = Set((clips + comps.flatMap(\.clips)).compactMap(\.media))
        b.clearContents()
        if let d = try? JSONEncoder().encode(Clippings(clips: clips, media: p.media.filter { used.contains($0.id) }, comps: comps, project: p.id)) { b.setData(d, forType: AppModel.clipType) }
    }

    /// Takes away what it put on the clipboard, and only that.
    func cut() {
        guard !keys.isEmpty || !clips.isEmpty else { return }
        copy()
        if keys.isEmpty { select(selection, lead: lead) }
        deleteSelection()
    }

    private var clippings: Clippings? { AppModel.clipboard.data(forType: AppModel.clipType).flatMap { try? JSONDecoder().decode(Clippings.self, from: $0) } }
    var canPaste: Bool { !(AppModel.clipboard.types ?? []).filter { [AppModel.clipType, AppModel.keyType, .fileURL, .png, .tiff].contains($0) }.isEmpty }
    var canPasteEffects: Bool { AppModel.clipboard.data(forType: AppModel.clipType) != nil && !selection.isEmpty }

    /// Pastes clips, keyframes, or files at the playhead.
    func paste() {
        let b = AppModel.clipboard
        if let d = b.data(forType: AppModel.keyType), let k = try? JSONDecoder().decode(KeyClippings.self, from: d) { paste(k); return }
        if let c = clippings, let first = c.clips.map(\.start).min() {
            let at = comp.snapToFrame(now)
            insertCopies(c.clips.map { var k = $0; k.start += at - first; return k }, comps: c.comps, media: c.media, from: c.project, name: c.clips.count == 1 ? "Paste Clip" : "Paste Clips", splits: true)
            // Between the shots of the main lane the next one follows, as with files from the library.
            if let end = clips.filter({ $0.lane == 0 }).map(\.end).max() { player.seek(end) }
            return
        }
        if let files = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty { place(files: files, at: .playhead); return }
        if let i = NSImage(pasteboard: b), let t = i.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { pastePicture(png) }
    }

    /// A picture without a file becomes one in the project's own folder.
    private func pastePicture(_ png: Data) {
        guard let p = project else { return }
        attempt {
            let folder = Places.assets(p.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var n = 1
            while FileManager.default.fileExists(atPath: folder.appendingPathComponent("Pasted \(n).png").path) { n += 1 }
            let u = folder.appendingPathComponent("Pasted \(n).png")
            try png.write(to: u)
            place(files: [u], at: .playhead)
        }
    }

    /// The order in which clips give and take when there are several of each.
    private static func inOrder(_ list: [Clip]) -> [Clip] { list.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) } }

    /// Keyframes land on the same properties of the selected clips, starting at the playhead; where only one property has selected keyframes,
    /// one property's keyframes go to that one. Keyframes of several clips are handed out one by one.
    private func paste(_ k: KeyClippings) {
        let chosen = Set(keys.map(\.prop))
        if chosen.count == 1, let r = chosen.first, canPasteKeys(on: r, k) { paste(k.rows, on: r); return }
        let owners = Set(chosen.map(\.clip)), list = AppModel.inOrder(changeable(owners.isEmpty ? aimed : comp.clips.filter { owners.contains($0.id) }, hint: "Select the clip to paste keyframes on."))
        guard !list.isEmpty else { return }
        let last = k.rows.compactMap(\.clip).max() ?? 0, here = list.allSatisfy { $0.contains(player.time) }
        var made: Set<KeyRef> = []
        editComp("Paste Keyframes") { c in
            for (n, clip) in list.enumerated() {
                guard let i = c.index(clip.id) else { continue }
                for r in k.rows where r.clip ?? 0 == min(n, last) {
                    var owner = PropRef.Owner.clip
                    if let type = r.effect { guard let e = clip.effects.first(where: { $0.type == type }) else { continue }; owner = .effect(e.id) }
                    if let m = r.mask { guard clip.masks.indices.contains(m) else { continue }; owner = .mask(clip.masks[m].id) }
                    // (Where the playhead isn't on all of them, each gets them at the time they had in their own clip.)
                    made.formUnion(c.clips[i].take(r, as: PropRef(clip.id, r.id, owner), from: here ? localTime(clip) : r.at ?? 0, frame: c.frame))
                }
            }
        }
        if made.isEmpty { say("These keyframes don’t fit this clip.") } else { keys = made }
    }

    /// Whether what was copied are keyframes of one property that this one can have too: numbers for numbers, places for places.
    func canPasteKeys(on r: PropRef) -> Bool { copiedKeys.map { canPasteKeys(on: r, $0) } ?? false }
    private func canPasteKeys(on r: PropRef, _ k: KeyClippings) -> Bool {
        guard Set(k.rows.map(\.id)).count == 1, let c = comp.clip(r.clip), !isLocked(c), let s = c.spec(r), s.animatable else { return false }
        return k.rows.allSatisfy { $0.keys.allSatisfy { $0.v.isSameKind(as: s.def) } }
    }
    func pasteKeys(on r: PropRef) { if let k = copiedKeys { paste(k.rows, on: r) } }
    private var copiedKeys: KeyClippings? { AppModel.clipboard.data(forType: AppModel.keyType).flatMap { try? JSONDecoder().decode(KeyClippings.self, from: $0) } }

    private func paste(_ rows: [KeyClippings.Row], on r: PropRef) {
        guard let row = rows.first, let k = comp.clip(r.clip) else { return }
        var made: [KeyRef] = []
        editComp("Paste Keyframes") { c in if let i = c.index(k.id) { made = c.clips[i].take(row, as: r, from: localTime(k), frame: c.frame) } }
        keys = Set(made)
    }

    /// Gives the selected clips the effects (and, if wanted, the placement and the masks) of the copied one.
    func pasteAttributes(effects: Bool = true, motion: Bool = false) {
        guard let copied = clippings, let from = copied.clips.first else { return }
        if !motion, from.effects.isEmpty {
            let moves = ClipProps.transform.contains { from.props[$0.id] != nil }
            say("“\(from.name)” has no effects.", moves ? [.init(title: "Paste Its Motion") { [weak self] in self?.pasteAttributes(motion: true) }] : [])
            return
        }
        var ids = Set(unlocked(clips).map(\.id))
        // With everything selected, the one it comes from is among them: it has all that already.
        if copied.project == project?.id, ids.count > 1 { ids.remove(from.id) }
        edit(motion ? "Paste Effects and Motion" : "Paste Effects") { p in
            for id in ids {
                // An effect that works inside a mask brings that one along.
                var names: [ID: ID] = [:]
                let masks = from.masks.filter { m in motion || from.effects.contains { $0.mask == m.id } }.map { m in var n = m; n.id = p.newID("k"); names[m.id] = n.id; return n }
                let fresh = from.effects.map { e in var n = e.copy(p.newID("e")); n.mask = e.mask.flatMap { names[$0] }; return n }
                _ = p.edit(compID) { c in
                    guard let i = c.index(id) else { return }
                    if effects { c.clips[i].add(fresh.filter { e in EffectRegistry.shared[e.type].map { $0.kind == .audio ? c.clips[i].kind.hasAudio : c.clips[i].kind.isVisual } ?? false }) }
                    if c.clips[i].kind.isVisual { c.clips[i].masks += masks }
                    if motion { for s in ClipProps.transform where c.clips[i].spec(s.id) != nil { c.clips[i].props[s.id] = from.props[s.id] }; c.clips[i].blend = from.blend }
                }
            }
        }
    }

    /// Copies of the selected clips, right after them.
    func duplicate() {
        let list = clips
        guard let a = list.map(\.start).min(), let b = list.map(\.end).max() else { return }
        insertCopies(list.map { var k = $0; k.start += b - a; return k }, name: list.count == 1 ? "Duplicate Clip" : "Duplicate Clips")
    }

    // MARK: Composition

    /// Changes the frame's size or rate. What is in the frame can go along: titles are laid out anew, what stood in a corner still does, and what
    /// filled the frame still fills it.
    func resize(_ width: Int, _ height: Int, fps: Double? = nil, scaleContents: Bool = false) {
        let w = min(max(16, width), 8192), h = min(max(16, height), 8192), id = compID
        let r = edit("Change Format") { p in
            let r = scaleContents ? Reframe.fit(id, w, h, in: &p) : (cut: [], barred: [])
            _ = p.edit(id) { c in c.width = w; c.height = h; if let fps { c.setRate(fps) } }
            return r
        }
        player.refresh()
        guard let r else { return }
        // What was offered for the shape before is out of place now.
        if toast?.busy == false { endToast() }
        let ids = r.cut.isEmpty ? r.barred : r.cut, clips = ids.count == 1 ? "One clip" : "\(ids.count) clips"
        if !r.cut.isEmpty {
            say("\(clips) \(ids.count == 1 ? "was" : "were") cropped to fill the new frame.", [seating(ids, comp.bars, .fit), seating(ids, "Blurred Bars", .fit, blurred: true)])
        } else if !ids.isEmpty {
            say("\(clips) \(ids.count == 1 ? "has" : "have") bars at the sides now.", [seating(ids, "Fill the Frame", .fill), seating(ids, "Blurred Bars", .fit, blurred: true)])
        }
    }
    /// Offered as long as one of them is there and sits otherwise.
    private func seating(_ ids: [ID], _ name: String, _ fit: FitMode, blurred: Bool = false) -> Toast.Button {
        let fits = { [weak self] in self?.comp.clips.contains { ids.contains($0.id) && ($0.fit != fit || $0.blursBars != blurred) } ?? false }
        return .init(title: name, fits: fits) { [weak self] in self?.seat(ids, fit, blurred: blurred, name) }
    }

    /// New clips of another shape than the frame: what there is to do about it. (Those that come after them follow their example.)
    /// What went wrong is more important and stays.
    func tellBars(_ new: Set<ID>) {
        guard let p = project, toast?.bad != true, case let (list, place) = Reframe.barred(new, comp, p), !list.isEmpty, case let ids = list.map(\.id) else { return }
        say("\(list.count == 1 ? "“\(list[0].title)” has" : "\(list.count) clips have") bars \(place).", [seating(ids, "Fill the Frame", .fill), seating(ids, "Blurred Bars", .fit, blurred: true)])
    }

    /// How clips of another shape than the frame sit in it: cut to fill it, or with bars that are black or a blurred copy of the clip.
    func seat(_ ids: [ID], _ fit: FitMode? = nil, blurred: Bool, _ name: String) {
        let comp = compID
        edit(name) { p in
            for k in ids {
                let new = p.newID("e")
                p.edit(comp) { c in if let i = c.index(k) { if let fit { c.clips[i].fit = fit }; c.clips[i].blurBars(blurred, new) } }
            }
        }
        visit(ids.compactMap { self.comp.clip($0) })
    }

    /// Whether a clip leaves bars in the frame, or has its blurred copy there. (Above other clips it is those that show beside it.)
    func hasBars(_ k: Clip) -> Bool {
        if k.blursBars { return true }
        guard k.lane == 0, [.video, .image, .comp].contains(k.kind), let s = Stage.size(k, evaluator, at: 0) else { return false }
        return s.x < comp.size.x * 0.97 || s.y < comp.size.y * 0.97
    }
}

extension Comp {
    /// The background beside a clip of another shape, as people call it.
    var bars: String { background == .black ? "Black Bars" : "Plain Bars" }
}

extension Project {
    /// Clips that are copied together, with new ids for them and for everything on them. What they hang on is the copy of it, or the
    /// same when it is one of the clips they will lie `beside`; else nothing.
    mutating func renewed(_ list: [Clip], files: [ID: ID] = [:], comps: [ID: ID] = [:], beside: [Clip] = []) -> [Clip] {
        var ids: [ID: ID] = [:], links: [ID: ID] = [:]
        for k in list { ids[k.id] = newID("c") }
        var seeds = ids
        for k in beside where ids[k.id] == nil { ids[k.id] = k.id }
        return list.map { k in
            var n = k
            n.id = ids[k.id]!
            n.media = k.media.map { files[$0] ?? $0 }
            n.comp = k.comp.map { comps[$0] ?? $0 }
            n.parent = k.parent.flatMap { ids[$0] }
            n.matte = k.matte.flatMap { m in ids[m.clip].map { Matte(clip: $0, kind: m.kind, inverted: m.inverted) } }
            if let l = k.link { if links[l] == nil { links[l] = newID("l") }; n.link = links[l] }
            for i in n.effects.indices { n.effects[i].id = newID("e") }
            for i in n.masks.indices {
                let old = n.masks[i].id
                n.masks[i].id = newID("k")
                for j in n.effects.indices where n.effects[j].mask == old { n.effects[j].mask = n.masks[i].id }
            }
            n.reseed(&seeds)
            return n
        }
    }
}

extension Clip {
    /// A moment that shows what it is, past a fade or a transition at its start. Titles take their time to come and go.
    var showing: Double { start + (kind == .text ? duration / 2 : min(duration / 2, 1)) }
}

private extension Value {
    func isSameKind(as o: Value) -> Bool {
        switch (self, o) {
        case (.number, .number), (.point, .point), (.color, .color), (.bool, .bool), (.text, .text): return true
        default: return false
        }
    }
}

private extension Clip {
    /// Puts copied keyframes on a property, from a time on, in place of those that are there. Which ones they are now; none when it can't have them.
    mutating func take(_ row: AppModel.KeyClippings.Row, as r: PropRef, from t: Double, frame: Double) -> [KeyRef] {
        guard let s = spec(r) else { return [] }
        var p = prop(r), new = Prop(p.value, keys: row.keys.map { var x = $0; x.t += t; x.v = s.coerce(x.v) ?? x.v; return x }, split: row.split ?? false)
        // Eases of x and y mean something else than one along the path.
        if s.isPosition, p.keys.isEmpty { p.split = new.split } else if s.kind == .point { new.setSplit(!s.isPosition || p.split) }
        p.keys.removeAll { old in new.keys.contains { abs(old.t - $0.t) < frame * 0.51 } }
        p.keys = (p.keys + new.keys).sorted { $0.t < $1.t }
        store(r, p)
        return new.keys.map { KeyRef(r, $0.t) }
    }

    /// The clip at another place, its animation with it. What follows a parent goes along with that anyway.
    func shifted(_ d: Vec2) -> Clip {
        guard parent == nil, spec("position") != nil else { return self }
        var k = self, p = prop("position")
        p.value = .point(p.value.point + d)
        for i in p.keys.indices { p.keys[i].v = .point(p.keys[i].v.point + d) }
        k.props["position"] = p
        return k
    }
}

extension Comp {
    /// A name that no clip has yet: "Rectangle", then "Rectangle 2". Lists and expressions know clips by their names.
    func freeName(_ n: String) -> String {
        let taken = Set(clips.map(\.name))
        return n.isEmpty || !taken.contains(n) ? n : (2...).lazy.map { "\(n) \($0)" }.first { !taken.contains($0) } ?? n
    }
}
