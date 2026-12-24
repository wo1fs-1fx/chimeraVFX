import AppKit
import EditAgent
import EditCore
import EditRender
import Foundation
import Observation
import UniformTypeIdentifiers

/// The shapes a new project can have.
struct FrameFormat: Identifiable, Hashable {
    let id: String
    let name: String
    let ratio: String
    /// The frame at 1080 lines.
    let width: Int
    let height: Int
    let use: String

    static let all = [
        FrameFormat(id: "landscape", name: "Landscape", ratio: "16:9", width: 1920, height: 1080, use: "For television, computers and video sites"),
        FrameFormat(id: "vertical", name: "Vertical", ratio: "9:16", width: 1080, height: 1920, use: "For phones: stories and short videos"),
        FrameFormat(id: "square", name: "Square", ratio: "1:1", width: 1080, height: 1080, use: "For posts and album covers"),
        FrameFormat(id: "portrait", name: "Portrait", ratio: "4:5", width: 1080, height: 1350, use: "For posts that fill more of a phone"),
        FrameFormat(id: "cinema", name: "Cinema", ratio: "21:9", width: 2560, height: 1080, use: "For films and music videos"),
    ]

    func size(lines: Int) -> (width: Int, height: Int) { (width * lines / 1080, height * lines / 1080) }
}

/// The start screen: which projects there are, which one is picked, and how new ones are made.
@MainActor @Observable
final class StartState {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored let posters = Posters()

    // MARK: Projects

    /// Newest first. nil until they have been read for the first time.
    private(set) var all: [ProjectInfo]?
    /// Those that can't be opened. They show too: a project that is just gone would be the worst news of all.
    private(set) var broken: [ProjectProblem] = []
    var search = "" { didSet { if search != oldValue { picked = search.isEmpty ? nil : shown.first?.id } } }
    var picked: ID?
    var renaming: ID?
    /// Cards in a row, for the arrow keys.
    @ObservationIgnored var columns = 3
    @ObservationIgnored private var watch: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pending: DispatchWorkItem?

    /// How the list is sorted.
    enum Order: String, CaseIterable { case edited, name; var title: String { self == .edited ? "Last Edited" : "Name" } }
    var order = Order(rawValue: Saved.text("projectOrder", "edited")) ?? .edited { didSet { Saved.set("projectOrder", order.rawValue) } }

    var shown: [ProjectInfo] {
        let words = search.lowercased().split(separator: " ")
        let found = (all ?? []).filter { p in let n = p.name.lowercased(); return words.allSatisfy { n.contains($0) } }
        return order == .edited ? found : found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @ObservationIgnored private var readings = 0
    /// Work on files that isn't done yet. What is read meanwhile can be from before it: a project just thrown away would show again for a moment.
    @ObservationIgnored private var busy = 0
    /// Reads the list again, away from the main thread.
    func reload() {
        guard let store = model?.store else { return }
        readings += 1
        let mine = readings
        DispatchQueue.global(qos: .userInitiated).async {
            let found = store.scan(), list = found.infos.sorted { $0.modified > $1.modified }, bad = found.problems.sorted { $0.modified > $1.modified }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                // (One that began earlier can end later, and knows less.)
                guard let self, mine == self.readings, self.busy == 0 else { return }
                if self.all != list { self.all = list }
                if self.broken != bad { self.broken = bad }
                if let p = self.picked, !list.contains(where: { $0.id == p }) { self.picked = nil }
            } }
        }
    }

    @ObservationIgnored private var watcher: Watcher?

    /// Called once there is a window.
    func begin() {
        guard let m = model else { return }
        FrameMemory.apply()
        posters.follow(m)
        watcher = Watcher { [weak self] in
            guard let self, let m = self.model else { return }
            if m.project == nil { self.follow() } else { m.tour.startOnce() }
            if self.reading?.id != m.project?.id { self.followFile() }
        }
    }

    /// Follows the projects folder: agents and scripts make and change projects, also the one that is open.
    private func follow() {
        reload()
        guard watch == nil else { return }
        try? FileManager.default.createDirectory(at: Places.projects, withIntermediateDirectories: true)
        // The folder itself goes away: from then on the one that takes its place counts.
        watch = events(of: Places.projects) { [weak self] what in if !what.isDisjoint(with: [.rename, .delete]) { self?.watch?.cancel(); self?.watch = nil } }
    }

    /// And the file of the open project: some programs write into it where it is, and the folder says nothing about that.
    private func followFile() {
        reading?.events?.cancel()
        reading = model?.project.map { p in (p.id, events(of: Places.projects.appendingPathComponent("\(p.id).json"))) }
    }
    @ObservationIgnored private var reading: (id: ID, events: DispatchSourceFileSystemObject?)?

    /// Something happens to a file or folder: a moment later `changed` looks what it was.
    private func events(of u: URL, first: @escaping @MainActor (DispatchSource.FileSystemEvent) -> Void = { _ in }) -> DispatchSourceFileSystemObject? {
        let f = Darwin.open(u.path, O_EVTONLY)
        guard f >= 0 else { return nil }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: f, eventMask: [.write, .extend, .attrib, .rename, .delete], queue: .main)
        s.setEventHandler { [weak self, unowned s] in MainActor.assumeIsolated {
            guard let self else { return }
            first(s.data)
            self.pending?.cancel()
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            self.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
        } }
        s.setCancelHandler { close(f) }
        s.resume()
        return s
    }

    /// - Parameter sure: it was like this a moment ago already.
    private func changed(sure: Bool = false) {
        if watch == nil { follow() }
        guard let m = model, let p = m.project else { return reload() }
        // (Saving puts a new file there.)
        followFile()
        // Unsaved work finds out by itself when it is saved.
        guard !m.unsaved, m.store.changedByOthers(p.id) else { return }
        let store = m.store
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try store.load(p.id) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                switch r {
                case .success(let new): m.takeOver(new)
                // (What a newer version wrote is fine. The first change here goes into a copy.)
                case .failure(let e) where (e as? Unreadable)?.isNewer == true: break
                case .failure where sure: if m.project?.id == p.id { m.saveAgain() }
                // Somebody may be in the middle of putting another one there.
                case .failure: DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { self?.changed(sure: true) } }
                }
            } }
        }
    }

    func open(_ id: ID) { renaming = nil; settle(); model?.open(id) }

    @ObservationIgnored private let files = DispatchQueue(label: "chimeraedit.projects", qos: .userInitiated)
    /// Waits until a rename, a copy… is done.
    func settle() { files.sync {} }

    /// Runs file work in the background, one thing after another, and reads the list again. Says why when it fails.
    private func work<R: Sendable>(_ f: @escaping @Sendable (ProjectStore) throws -> R, then done: @escaping @MainActor (R) -> Void = { _ in }) {
        // (With a store of its own: should the person open the project in the meantime, the model's store sees that the file is newer.)
        guard let folder = model?.store.folder else { return }
        let store = ProjectStore(folder: folder)
        busy += 1
        files.async {
            let r = Result { try f(store) }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                self?.busy -= 1
                switch r {
                case .success(let v): done(v)
                case .failure(let e): self?.model?.say(e.localizedDescription, bad: true)
                }
                self?.reload()
            } }
        }
    }

    func rename(_ id: ID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !n.isEmpty, let i = all?.firstIndex(where: { $0.id == id }), all?[i].name != n else { return }
        all?[i].name = n
        work { s in var p = try s.load(id); p.name = n; try s.save(p) }
    }

    func duplicate(_ id: ID) {
        guard let p = all?.first(where: { $0.id == id }) else { return }
        let n = freeName(p.name + " Copy")
        work { s in _ = try s.duplicate(id, name: n) }
    }

    func reveal(_ id: ID) { Finder.show([Places.projects.appendingPathComponent("\(id).json")]) }

    func askToTrash(_ id: ID) {
        guard let name = all?.first(where: { $0.id == id })?.name ?? broken.first(where: { $0.id == id })?.name else { return }
        if model?.exports.needs(id) == true { model?.say("“\(name)” is being exported and needs its files until that’s done.", bad: true); return }
        model?.panels.question = Question(title: "Move “\(name)” to the Trash?", text: "The videos, pictures and sound it uses stay where they are.", button: "Move to Trash", danger: true) { [weak self] in self?.trash(id) }
    }

    private func trash(_ id: ID) {
        // The next one is picked, so several can go one after another.
        if let i = shown.firstIndex(where: { $0.id == id }) { let rest = shown.filter { $0.id != id }; picked = picked == nil || rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id }
        all?.removeAll { $0.id == id }; broken.removeAll { $0.id == id }
        work({ s in try s.remove(id) }) { [weak self] in self?.removed($0) }
    }

    /// What the person threw away here, for ⌘Z.
    private(set) var thrown: [ProjectStore.Removed] = []

    /// A project is in the Trash now, by an agent's hand or the person's own.
    func removed(_ r: ProjectStore.Removed, by who: String? = nil) {
        posters.forget(r.id)
        if who == nil { thrown.append(r) }
        model?.say(who.map { "\($0) moved “\(r.name)” to the Trash." } ?? "“\(r.name)” is in the Trash.", [.init(title: "Undo") { [weak self] in self?.bringBack(r) }])
    }
    func bringBack(_ r: ProjectStore.Removed) {
        thrown.removeAll { $0.id == r.id }
        model?.endToast()
        work({ s in try s.bringBack(r) }) { [weak self] in self?.picked = $0 }
    }

    /// Says why a project can't be opened, and what can be done about it.
    func explain(_ p: ProjectProblem) {
        let show = { [weak self] in self?.reveal(p.id) ?? () }
        if p.isNewer {
            model?.panels.question = Question(title: "“\(p.name)” needs a newer chimeraEDIT", text: "It was last saved with a newer version of the app. Nothing is wrong with it: update chimeraEDIT, then it opens.", button: "Show in Finder", action: show)
        } else if let v = p.last {
            model?.panels.question = Question(title: "“\(p.name)” is damaged", text: "Its file can’t be read: \(p.why).\n\nThere is a version of it from \(Ago.at(v.head.at)): \(clipsText(v.head.clips)), \(lengthText(v.head.duration)) long. The damaged file is kept, too.", button: "Open That Version",
                                              other: .init(button: "Show in Finder", danger: false, action: show)) { [weak self] in self?.repair(p.id) }
        } else {
            model?.panels.question = Question(title: "“\(p.name)” is damaged", text: "Its file can’t be read: \(p.why).\n\nNo earlier version of it was kept. If you have a backup, from Time Machine for example, put the file from there in its place.", button: "Show in Finder", action: show)
        }
    }

    private func repair(_ id: ID) { work({ s in try s.repair(id) }) { [weak self] _ in self?.open(id) } }

    // MARK: New projects

    /// 1080 or 2160: the shorter side of new frames.
    var lines = Int(Saved.number("newLines", 1080)) { didSet { Saved.set("newLines", Double(lines)) } }
    var fps = Saved.number("newFps", 30) { didSet { Saved.set("newFps", fps) } }
    /// What ⌘N makes: the format used last.
    var format = Saved.text("newFormat", "landscape") { didSet { Saved.set("newFormat", format) } }
    var customWidth = Int(Saved.number("newWidth", 1920)) { didSet { Saved.set("newWidth", Double(customWidth)) } }
    var customHeight = Int(Saved.number("newHeight", 1080)) { didSet { Saved.set("newHeight", Double(customHeight)) } }
    /// The usual four, and another one when it was set for a custom format.
    var rates: [(Double, String)] { ([24.0, 25, 30, 60].contains(fps) ? [24, 25, 30, 60] : [24, 25, 30, 60, fps].sorted()).map { ($0, FrameRate($0).name) } }

    func size(_ id: String) -> (width: Int, height: Int) { FrameFormat.all.first { $0.id == id }?.size(lines: lines) ?? (customWidth, customHeight) }

    /// Makes a project in a format (the last one used, when none is given) and opens it.
    func create(_ id: String? = nil) {
        if let id { format = id }
        let s = size(format)
        model?.panels.over = nil
        model?.create(freeName("Untitled"), width: s.width, height: s.height, fps: fps)
    }

    /// "Untitled", "Untitled 2", …
    func freeName(_ base: String) -> String {
        let used = Set((all ?? model?.store.list() ?? []).map { $0.name.lowercased() })
        if !used.contains(base.lowercased()) { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !used.contains($0.lowercased()) } ?? base
    }

    /// Files are held over the window.
    var hovering = false
    /// Files being looked at for a new project.
    private(set) var looking = 0

    func chooseFiles() {
        start(from: Finder.choose("Choose videos, pictures or sound, or a folder with them. The project gets the size and frame rate of the first video.", "Start", AppModel.importable + [.json], several: true))
    }

    /// The same with files that another program has yet to hand over.
    func start(with p: Promised) {
        guard looking == 0 else { return }
        let n = p.kinds.count
        looking = n
        p.receive { [weak self] files, why in
            guard let self else { return }
            self.looking = 0
            self.start(from: files)
            if let why { self.model?.say(Intake.missing(n - files.count, of: n, why), bad: true) }
        }
    }

    /// Makes a project that fits the first video (size, frame rate, name) with the files on its timeline. Files that were `converted` for it
    /// lie in a folder that isn't needed any more when the project has its own copies.
    func start(from urls: [URL], converted: Bool = false) {
        guard !urls.isEmpty, looking == 0 else { return }
        // Projects from another Mac or a backup.
        let projects = urls.filter { $0.pathExtension.lowercased() == "json" }
        if !projects.isEmpty { return work({ s in try projects.map { try s.take($0).id } }) { [weak self] ids in if let id = ids.first { self?.open(id) } } }
        looking = urls.count
        let lines = lines, fps = fps, own = size(format), still = Saved.number("pictureLength", 4)
        DispatchQueue.global(qos: .userInitiated).async {
            let looked = Intake(urls.filter { !Intake.isCaptions($0) }, for: nil), foreign = looked.foreign
            var made = looked.found.isEmpty ? nil : StartState.project(with: looked.found, lines: lines, fps: fps, own: own, still: still)
            if urls.count == 1, urls[0].hasDirectoryPath || looked.files.first.map({ $0.path != urls[0].path }) ?? false { made?.name = StartState.title(urls[0].lastPathComponent) }
            let new = made
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self, let m = self.model else { return }
                self.looking = 0
                if var p = new {
                    p.name = self.freeName(p.name)
                    p.id = m.store.freeID(p.name)
                    m.attempt {
                        for i in p.media.indices { p.media[i].path = Places.path(try Places.kept(URL(fileURLWithPath: p.media[i].path), project: p.id), project: p.id) }
                        try m.store.save(p)
                    }
                    if converted, p.media.allSatisfy({ $0.path.hasPrefix("asset:") }) { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
                    m.open(p)
                    let bars = { [weak m, p] in if let m, m.project?.id == p.id { m.tellBars(Set(p.mainComp.clips.map(\.id))) } }
                    if m.tour.isKnown { bars() } else { m.tour.then = bars }
                    if let c = Intake.captions(in: urls) { m.writeCaptions(from: c) }
                }
                m.tell(looked)
                // What has to be converted joins the others later. Alone, it makes the project when it is ready.
                if foreign.isEmpty { return }
                if new == nil { m.offerToConvert(foreign) { [weak self] in self?.start(from: $0, converted: true) } } else { m.place(files: foreign, at: .playhead) }
            } }
        }
    }

    /// The project files make: like the first video; for pictures alone, upright when the first one is; otherwise as new projects are.
    nonisolated static func project(with items: [MediaItem], lines: Int, fps: Double, own: (width: Int, height: Int), still: Double) -> Project {
        var w = own.width, h = own.height, rate = fps
        if let v = items.first(where: { $0.kind == .video && $0.width > 0 && $0.height > 0 }) {
            // Encoders want even sizes.
            w = min(8192, max(16, v.width / 2 * 2)); h = min(8192, max(16, v.height / 2 * 2))
            if v.fps >= 10 { rate = FrameRate(min(v.fps, 120)).value }
        } else if let i = items.first(where: { $0.kind == .image && $0.width > 0 }) {
            let long = lines * 16 / 9
            (w, h) = i.height > i.width ? (lines, long) : (long, lines)
        }
        let first = items.first { $0.kind == .video } ?? items[0]
        var p = Project(id: "new", name: title(first.name), width: w, height: h, fps: rate)
        for var m in items where !p.media.contains(where: { $0.path == m.path }) { m.id = p.newID("m"); p.media.append(m) }
        var c = p.mainComp
        for m in p.media {
            var k = Clip(id: p.newID("c"), kind: m.kind == .video ? .video : (m.kind == .image ? .image : .audio), name: m.name, lane: m.kind == .audio ? -1 : 0, duration: m.duration > 0 ? m.duration : still)
            k.media = m.id
            // Pictures and videos one after another, sound from the start.
            Timeline.place(k, m.kind == .audio ? .free : .append, in: &c)
        }
        p.mainComp = c
        return p
    }

    /// "summer_trip-01.MOV" → "Summer trip 01"
    nonisolated static func title(_ file: String) -> String {
        let base = file.contains(".") ? (file as NSString).deletingPathExtension : file
        let t = base.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").split(separator: " ").joined(separator: " ")
        return t.isEmpty ? "Untitled" : t.prefix(1).uppercased() + t.dropFirst().prefix(59)
    }

    // MARK: Keys

    /// Arrows move, Return opens, letters search. True when the key was used.
    func handle(_ e: NSEvent) -> Bool {
        guard let m = model, m.project == nil, m.panels.question == nil, e.modifierFlags.isDisjoint(with: [.control, .option]) else { return false }
        let list = shown
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "f" { return find(nil) }
        if let t = e.window?.firstResponder as? NSText {
            // Down goes from the search field to what it found.
            guard e.keyCode == 125, !list.isEmpty, let f = Anchor.field("projects"), t.delegate === f else { return false }
            e.window?.makeFirstResponder(nil)
            picked = picked ?? list[0].id
            return true
        }
        if e.modifierFlags.contains(.command) {
            guard e.keyCode == 51, let p = picked else { return false }
            askToTrash(p)
            return true
        }
        switch Int(e.keyCode) {
        case 123, 124, 125, 126: move([123: -1, 124: 1, 125: columns, 126: -columns][Int(e.keyCode)] ?? 0, in: list)
        case 36, 76: guard let p = picked ?? (search.isEmpty ? nil : list.first?.id) else { return false }; open(p)
        case 53: if !search.isEmpty { search = "" } else { picked = nil }
        default:
            guard list.count > 1 || !search.isEmpty, let c = e.characters, c.count == 1, let u = c.unicodeScalars.first, CharacterSet.alphanumerics.contains(u) else { return false }
            return find(c)
        }
        return true
    }

    /// After a click on a project the keys are about it, no longer about the search.
    func pick(_ id: ID) {
        picked = id
        if let f = Anchor.field("projects"), f.currentEditor() != nil { f.window?.makeFirstResponder(nil) }
    }

    /// Goes to the search field, and types a letter behind what is there.
    private func find(_ letter: String?) -> Bool {
        guard let f = Anchor.field("projects"), f.window?.makeFirstResponder(f) ?? false, let t = f.currentEditor() as? NSTextView else { return false }
        if let letter {
            t.selectedRange = NSRange(location: t.string.utf16.count, length: 0)
            t.insertText(letter, replacementRange: t.selectedRange)
        }
        return true
    }

    private func move(_ by: Int, in list: [ProjectInfo]) {
        guard !list.isEmpty else { return }
        guard let i = list.firstIndex(where: { $0.id == picked }) else { picked = list[0].id; return }
        let to = i + by
        if to >= 0, to < list.count { picked = list[to].id } else if by > 1, i / columns < (list.count - 1) / columns { picked = list[list.count - 1].id }
    }
}

/// "2 hours ago".
enum Ago {
    private static let f: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateTimeStyle = .named
        return f
    }()
    static func text(_ d: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(d)
        if s < 45 { return "just now" }
        if s > 86400 * 60 {
            let day = Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.abbreviated).day()
            return d.formatted(Calendar.current.isDate(d, equalTo: now, toGranularity: .year) ? day : day.year())
        }
        return f.localizedString(for: d, relativeTo: now)
    }
    /// "now", "3 min", "2 h", "5 d": for narrow lists.
    static func short(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        return s < 10 ? "now" : (s < 60 ? "\(s) s" : (s < 3600 ? "\(s / 60) min" : (s < 86400 ? "\(s / 3600) h" : "\(s / 86400) d")))
    }
}

extension Ago {
    private static func format(_ day: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.setLocalizedDateFormatFromTemplate(day)
        return f
    }
    private static let time = { let f = format(""); f.dateStyle = .none; f.timeStyle = .short; return f }()
    private static let day = format("EEEEMMMd"), year = format("yMMMd")

    /// "Today, 2:20 PM", "Yesterday, 11:05 AM", "Monday, Dec 14, 9:12 AM".
    static func moment(_ d: Date, now: Date = Date()) -> String {
        let c = Calendar.current, t = time.string(from: d)
        if c.isDate(d, inSameDayAs: now) { return "Today, \(t)" }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "Yesterday, \(t)" }
        return "\((c.isDate(d, equalTo: now, toGranularity: .year) ? day : year).string(from: d)), \(t)"
    }
    /// In the middle of a sentence: "today at 2:20 PM".
    static func at(_ d: Date) -> String {
        let m = moment(d), i = m.range(of: ", ", options: .backwards), s = i.map { m.replacingCharacters(in: $0, with: " at ") } ?? m
        return ["Today", "Yesterday"].contains { s.hasPrefix($0) } ? s.prefix(1).lowercased() + s.dropFirst() : s
    }
}

func clipsText(_ n: Int) -> String { n == 1 ? "1 clip" : "\(n) clips" }

/// "0:15", "1:02:10": how long something is.
func lengthText(_ t: Double) -> String {
    let s = max(0, Int(t.rounded()))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
