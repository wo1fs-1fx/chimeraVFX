import AppKit
import EditAgent
import EditCore
import EditEffects
import EditRender
import Foundation
import Observation

/// The open project and everything the panels share: what is selected, the undo history, saving.
/// Panels read from it (it is observable) and change things only through its methods, so every change can be undone,
/// is saved, and shows up everywhere, whether a person or an agent made it.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let store = ProjectStore()
    /// Files, sound and cutouts for the viewer.
    @ObservationIgnored let media = MediaPool()
    @ObservationIgnored let mixer = Mixer()
    @ObservationIgnored let subjects = SubjectFinder()

    let player: Player
    let timeline = TimelineState()
    let viewer = ViewerState()
    let panels = PanelState()
    let agents = AgentState()
    let start = StartState()
    let exports = ExportQueue()
    let files = FileWatch()
    let palette = CommandList()
    let tour = Tour()
    /// What the library shows and what is selected in it, while there is one.
    @ObservationIgnored weak var library: LibraryState?

    init() {
        player = Player(media: media, mixer: mixer, subjects: subjects)
        player.model = self
        start.model = self
        exports.model = self
        files.follow(self)
        palette.model = self
        tour.model = self
    }

    // MARK: The project

    /// nil while the start screen shows.
    private(set) var project: Project? { didSet { sum() } }
    /// Goes up with every change.
    private(set) var revision = 0
    /// Compositions opened inside one another; the last one is on the timeline. Empty for the main one.
    private(set) var trail: [ID] = [] { didSet { sum() } }

    /// What the bars and lists around the timeline show of the project. `project` is a new one with every step of a drag and wakes everything
    /// that reads it; this is only set when something in it is different.
    struct Gist: Equatable {
        /// nil while the start screen shows.
        var id: ID?, name = "", media: [MediaItem] = []
        /// The names of the compositions in `trail`.
        var path: [String] = []
        // The composition on the timeline.
        var width = 0, height = 0, rate = FrameRate(30), duration = 0.0, magnetic = true, isEmpty = true
    }
    private(set) var gist = Gist()
    /// Whether anybody can see the window: what is only for the eye waits while nobody can.
    var seen = true {
        didSet {
            guard seen != oldValue else { return }
            player.screen.setVisible(seen); start.posters.visible = seen
            if seen { tellWhatIsLeft() }
        }
    }
    private func sum() {
        let p = project, c = comp
        let g = Gist(id: p?.id, name: p?.name ?? "", media: p?.media ?? [], path: trail.map { p?.comp($0)?.name ?? $0 }, width: c.width, height: c.height, rate: c.rate, duration: c.duration, magnetic: c.magnetic, isEmpty: c.clips.isEmpty)
        if g != gist { gist = g }
    }

    /// The composition on the timeline.
    var comp: Comp { project?.comp(trail.last) ?? project?.mainComp ?? AppModel.nothing }
    var compID: ID { comp.id }
    static let nothing = Comp(id: "nothing", name: "")

    // MARK: What is selected

    /// The selected clips.
    private(set) var selection: Set<ID> = []
    /// The clip the inspector shows: the one clicked last.
    private(set) var lead: ID?
    var keys: Set<KeyRef> = []
    /// What `keyGroups` gave the last time.
    @ObservationIgnored var grouped: (revision: Int, comp: ID, keys: Set<KeyRef>, list: [(prop: PropRef, indexes: [Int])])?
    var transition: TransitionRef? { didSet { if transition != nil { cutIsNew = true } } }
    var marker: ID?
    /// The edge that was clicked or dragged last: “,” and “.” move it on by frames.
    var edge: ClipEdge? { didSet { if edge != nil { cutIsNew = true } } }
    /// The playhead hasn't gone anywhere since one of these two was taken hold of.
    @ObservationIgnored var cutIsNew = false
    /// The effect and the mask being worked on, within the lead clip.
    var effect: ID?
    var mask: ID?

    var clip: Clip? { comp.clip(lead) }
    /// What is selected. (Asked for by dozens of menu commands at once.)
    var clips: [Clip] { selection.isEmpty ? [] : comp.clips.filter { selection.contains($0.id) } }

    // MARK: Sound (Sound/)

    /// What listens to files for the person.
    @ObservationIgnored private(set) lazy var helper = Helper(self)
    @ObservationIgnored private(set) lazy var captions = CaptionsForm()

    // MARK: Messages

    struct Toast: Equatable {
        struct Button {
            let title: String
            /// Whether it still does what is meant: asked after every change of the project. When it doesn't, the message goes away.
            var fits: (@MainActor () -> Bool)?
            let run: @MainActor () -> Void
        }
        let text: String
        let bad: Bool
        let id: Int
        var buttons: [Button] = []
        /// Something is being done, and this says what: it stays until that is over.
        var busy = false
        /// How much of that is done, from 0 to 1.
        var share: (@MainActor () -> Double)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }
    private(set) var toast: Toast?
    /// The pointer is on the message: it stays.
    var toastHeld = false
    /// What the renderer couldn't draw as it should, by clip or effect.
    var problems: [ID: String] = [:]
    /// What effects looked for in the picture and didn't find. Nothing is wrong with it: a person may come later.
    var notes: [ID: String] = [:]
    /// Clips an agent changed a moment ago: they glow.
    private(set) var glowing: [ID: Date] = [:]
    @ObservationIgnored private var toasts = 0
    /// Counts the undo steps that were made.
    @ObservationIgnored private(set) var steps = 0
    /// Files being looked at before they appear in the project.
    var importing = 0
    /// Files that are being listened to or looked through, with the word for it.
    var searching: [ID: String] = [:]
    /// Copies being made of files macOS can't open, one after another. (Library/Converting.swift)
    var conversions: [Conversion] = []
    /// The parts of files that are marked for use. (Looking.swift)
    var parts: [ID: MarkedPart] = [:]
    /// Keys for the file in the library that the viewer shows. They come first: people mean what they look at.
    @ObservationIgnored var looked: ((NSEvent) -> Bool)?

    /// A short message at the bottom of the window, with buttons for what one may want to do next ("Undo", "Show in Finder").
    func say(_ text: String, bad: Bool = false, busy: Bool = false, share: (@MainActor () -> Double)? = nil, _ buttons: [Toast.Button] = []) {
        toasts += 1
        let t = Toast(text: text, bad: bad, id: toasts, buttons: buttons, busy: busy, share: share)
        toast = t
        toastHeld = false
        if !busy { endToast(t.id, after: buttons.isEmpty ? (bad ? 6 : 3) : 9) }
    }

    func endToast() {
        let was = toast
        toast = nil; toastHeld = false
        // (Somebody who clicked its own message away doesn't want to see it again.)
        if was?.busy == false { ongoing?.tell() }
    }
    /// One whose buttons don't do what is meant any more goes away.
    private func checkToast() { if let t = toast, t.buttons.contains(where: { !($0.fits?() ?? true) }) { endToast() } }
    private func endToast(_ id: Int, after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in MainActor.assumeIsolated {
            guard let self, self.toast?.id == id else { return }
            if self.toastHeld { self.endToast(id, after: 1) } else { self.endToast() }
        } }
    }

    /// What goes on in the background: its message comes back after another one, and Escape stops it when it can be stopped.
    @ObservationIgnored var ongoing: (tell: @MainActor () -> Void, stop: (@MainActor () -> Void)?)?

    /// Runs something that can fail and says why when it does.
    func attempt(_ work: () throws -> Void) { do { try work() } catch { say("\(error.localizedDescription)", bad: true) } }

    /// The same for what may take a while: it is done away from the main thread, and what comes of it is used here.
    func attempt<R>(_ work: @escaping () throws -> R, then: @escaping @MainActor (R) throws -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try work() }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.attempt { try then(r.get()) } } }
        }
    }

    // MARK: Opening and saving

    /// Opens a project from its file. The one that is open already stays as it is: it can be newer than its file.
    func open(_ id: ID) {
        if project?.id != id { whenSaved { [weak self] in guard let self else { return }; self.attempt { self.begin(try self.store.load(id)) } } }
    }

    func open(_ p: Project) { whenSaved { [weak self] in self?.begin(p) } }

    private func begin(_ p: Project) {
        forget()
        project = p
        revision += 1
        ChimeraFX.prepare(p, at: player.time)
        player.seek(0)
        timeline.fit(0, max(10, comp.duration))
        Saved.set("lastProject", p.id)
        player.refresh()
        if !store.exists(p.id) { saveSoon() }
        let odd = store.remarks(p.id)
        if let first = odd.first { say("Not all of this file could be used: \(first)\(odd.count > 1 ? " (and \((odd.count - 1).formatted()) more)" : ""). When you change the project, the file as it was goes to the trash folder.", bad: true) }
    }

    /// Back to the start screen.
    func close() {
        whenSaved { [weak self] in
            self?.forget()
            // The disk with its files can be ejected then. (Not those that are being exported, or that another project shows by then.)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { MediaPool.closeFiles(after: 1.5) }
        }
    }

    /// Lets go of the open project, saved or not, and of what was going on in it: in the next one the same ids are other things.
    private func forget() {
        keepVersion()
        player.pause()
        player.tryOut(nil)
        viewer.endPick(nil)
        viewer.bypass = []; viewer.typing = nil; viewer.shaping = nil; viewer.fullScreen = false; viewer.tool = .select
        Flyout.shared.close()
        StudioWindow.close()
        saving?.cancel()
        unsaved = false; saveProblem = nil
        project = nil
        Steadying.shared.prepare(nil)
        trail = []; doors = [:]
        breakGesture()
        undone = []; done = []
        clearSelection()
        problems = [:]; notes = [:]; parts = [:]; searching = [:]
        timeline.opened = []; timeline.curves = []; timeline.renaming = nil
        checkToast()
        Saved.set("lastProject", nil)
    }

    @discardableResult
    func create(_ name: String, width: Int, height: Int, fps: Double) -> Project {
        let p = Project(id: store.freeID(name), name: name, width: width, height: height, fps: fps)
        whenSaved { [weak self] in guard let self else { return }; self.attempt { try self.store.save(p) }; self.begin(p) }
        return p
    }

    /// There are changes that aren't on disk yet.
    private(set) var unsaved = false
    /// Why they can't be saved, in plain words. It is tried again and again.
    private(set) var saveProblem: String?
    /// The message that said so.
    @ObservationIgnored private var complaint: Toast?
    /// Seconds: how long the work rests before it is saved, how long it waits for that at most, how long until the next try after a failure.
    @ObservationIgnored var saveDelay = (rest: 0.4, most: 2.0, again: 10.0)
    @ObservationIgnored private var saving: DispatchWorkItem?
    @ObservationIgnored private var unsavedSince = Date()
    @ObservationIgnored private var writing = false
    @ObservationIgnored private let disk = DispatchQueue(label: "chimeraedit.save", qos: .userInitiated)

    private func saveSoon() {
        if !unsaved { unsaved = true; unsavedSince = Date() }
        save(in: min(saveDelay.rest, max(0, saveDelay.most - Date().timeIntervalSince(unsavedSince))))
    }

    private func save(in seconds: Double) {
        saving?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saving = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Writes a version of the project, with what led to it.
    private func writer(_ p: Project, patience: Double = 20) -> @Sendable () -> Result<Void, Error> {
        let store = store, what = done.last?.name ?? "", who = done.last?.who ?? ""
        return { Result { try store.save(p, what: what, who: who, patience: patience) } }
    }

    /// Writes the project in the background. Another program can hold the file for a while: no second one waits for it then.
    private func save() {
        guard unsaved, !writing, let p = project else { return }
        writing = true
        let version = revision, write = writer(p)
        disk.async {
            let r = write()
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.writing = false
                guard self.unsaved else { return }
                guard self.project?.id == p.id else { return self.saveSoon() }
                let first = self.saveProblem == nil
                self.saved(version, r)
                if first, let why = self.saveProblem, why != AppModel.half { self.say("“\(p.name)” is not saved. \(why)", bad: true); self.complaint = self.toast }
            } }
        }
    }

    /// What became of a version of the project that was to be written.
    private func saved(_ version: Int, _ r: Result<Void, Error>) {
        var problem: Error?
        if case .failure(let e) = r { problem = e }
        let half = (problem as? ProjectChanged)?.isHalf ?? false
        // Somebody else saved it since it was read here: both versions stay, theirs on screen and this one an undo away.
        if !half, problem is ProjectChanged, let id = project?.id, let theirs = try? store.load(id) { takeOver(theirs); problem = nil }
        if (problem as? Unreadable)?.isNewer == true, goOnInACopy() { return }
        if let m = problem?.localizedDescription {
            saveProblem = half ? AppModel.half : m.hasPrefix(Files.full) ? "The disk is full." : (m.contains("denied") || m.contains("not permitted") || m.contains("Read-only") ? "Its folder can’t be changed." : m)
        } else if saveProblem != nil {
            saveProblem = nil
            if let c = complaint, toast == c { endToast() }
        }
        unsavedSince = Date()
        if problem != nil { save(in: half ? 3.5 : saveDelay.again) } else if version == revision { saving?.cancel(); unsaved = false } else { save(in: saveDelay.rest) }
    }

    /// Half a file is there. In a moment it is whole, or nobody is writing it and it is replaced: nothing to worry anybody about.
    private static let half = "Another program is writing its file at the moment."

    /// Waits until everything is on disk. False when it can't be: `saveProblem` says why, or another program had changed the file and
    /// both versions are here now.
    @discardableResult
    func saveNow() -> Bool {
        endTyping()
        guard unsaved, let p = project else { return true }
        // (A version that is being written at this moment comes first.)
        saved(revision, disk.sync(execute: writer(p, patience: 4)))
        return !unsaved
    }

    /// The file is gone, or nobody can read it any more, while its project is open. All of it is still here, so it is written again.
    func saveAgain() {
        guard let p = project, !unsaved else { return }
        say("The file of “\(p.name)” was \(store.exists(p.id) ? "damaged" : "moved or thrown away") by another program. It is saved again.")
        saveSoon()
    }

    /// A chimeraEDIT that is newer than this one has changed the project: this one can't read the file any more, and leaves it alone.
    private func goOnInACopy() -> Bool {
        guard let mine = project, let copy = try? store.duplicate(mine, name: start.freeName(mine.name + " Copy")) else { return false }
        begin(copy)
        say("“\(mine.name)” was changed with a newer chimeraEDIT, which this one can’t open. What you have here is “\(copy.name)” now.", bad: true)
        return true
    }

    /// What is in the file when the project is closed can be gone back to, whatever happens to the file later.
    private func keepVersion() {
        guard let id = project?.id else { return }
        disk.async { [store] in store.keep(id) }
    }

    /// Before the app quits: waits for what is still being written.
    func finish() {
        keepVersion()
        disk.sync {}
        Saved.set("falls", nil)
    }

    /// A value that is being typed is taken over, as with a click elsewhere: it would be lost, or missing in what is made of the project.
    func endTyping() { for w in NSApplication.shared.windows where w.firstResponder is NSText { w.makeFirstResponder(nil) } }

    /// Runs what takes the open project away once all of it is on disk. When it can't be saved it stays, and the person is asked.
    func whenSaved(_ next: @escaping @MainActor () -> Void) { if saveNow() { next() } else { askAboutSaving(next) } }

    /// For when `saveNow()` said no.
    func askAboutSaving(_ next: @escaping @MainActor () -> Void) {
        // (With two versions there is nothing to ask: a message offers the other one.)
        guard let p = project, let why = saveProblem else { return }
        panels.over = nil; panels.showExport = false
        panels.question = Question(title: "“\(p.name)” can’t be saved", text: "\(why)\n\nWhat you changed since it was last saved is only here.", button: "Try Again",
                                   other: .init(button: "Discard Changes") { [weak self] in self?.forget(); next() }) { [weak self] in self?.whenSaved(next) }
    }

    // MARK: Changing things

    /// A version of the project to go back to, with what was selected then.
    struct Step {
        fileprivate(set) var name: String, who: String?, before: Project
        let selection: Set<ID>, lead: ID?, keys: Set<KeyRef>, transition: TransitionRef?, marker: ID?, effect: ID?, mask: ID?, trail: [ID]
        fileprivate(set) var playhead: Double
        /// Where the change took it.
        fileprivate(set) var led: Double?
    }
    private(set) var done: [Step] = []
    private(set) var undone: [Step] = []
    /// A drag or slider move in progress: its many small changes become one undo step.
    @ObservationIgnored private(set) var gesture: String?
    /// The project as it was when the gesture began. Drags work out their result from this, not from the last small step.
    @ObservationIgnored private(set) var base: Project?
    /// What could be redone when it began.
    @ObservationIgnored private var redoable: [Step] = []
    /// A gesture that another change put an end to, and when it was last heard of.
    @ObservationIgnored private var broken: (name: String, at: Double)?

    private func step(_ name: String, _ who: String?, _ before: Project) -> Step {
        Step(name: name, who: who, before: before, selection: selection, lead: lead, keys: keys, transition: transition, marker: marker, effect: effect, mask: mask, trail: trail, playhead: player.time)
    }
    private func record(_ s: Step) {
        // Several steps were taken back, and Redo won't bring them back after this: how it was with them stays as a version.
        if undone.count > 2, let top = undone.first { disk.async { [store] in store.keep(top.before, what: top.name, who: top.who ?? "") } }
        done.append(s)
        steps += 1
        if done.count > 300 { done.removeFirst(done.count - 300) }
        undone = []
    }

    /// Every change goes through here. Changes with the same `gesture` are one undo step until `endGesture()`. What changes nothing leaves none.
    /// When a clip of a ready-made title gets another length, all of the title does, unless `edges` is false. When one of its texts is gone, the
    /// others close up, unless `lines` is false. The beats of a song go along with it, unless `beats` is false.
    @discardableResult
    func edit<R>(_ name: String, gesture g: String? = nil, who: String? = nil, edges: Bool = true, lines: Bool = true, beats: Bool = true, _ change: (inout Project) throws -> R) rethrows -> R? {
        guard let before = project else { return nil }
        var p = before
        let r = try change(&p)
        // Boxes, lines and sizes of ready-made titles follow their words. (That can also put back what was just typed.)
        TitleUse.follow(from: before, to: &p, edges: edges, lines: lines)
        Timeline.namesFollow(from: before, to: &p)
        if beats { Timeline.beatsFollow(from: before, to: &p) }
        guard !p.same(as: before) else { return r }
        if g == nil || g != gesture {
            breakGesture()
            let ahead = undone
            record(step(name, who, before))
            if let g { gesture = g; base = before; redoable = ahead }
        }
        take(p)
        return r
    }

    /// Like `edit`, for drags: `change` always starts from the project as it was before the gesture. nil when nothing happened,
    /// because another change came in between: what is left of the drag then would start from the wrong place.
    @discardableResult
    func drag<R>(_ name: String, _ g: String, edges: Bool = true, _ change: (inout Project) throws -> R) rethrows -> R? {
        // (Some drags always have the same name. After a rest it is a new one.)
        if let b = broken, b.name == g, CACurrentMediaTime() - b.at < 2 { broken?.at = CACurrentMediaTime(); return nil }
        let from = gesture == g ? base : nil
        // (Beats only go by where it began: one that was taken off would come back when a drag goes over it and back.)
        return try edit(name, gesture: g, edges: false, beats: false) { p in
            if let from { p = from }
            let start = p, r = try change(&p)
            TitleUse.follow(from: start, to: &p, edges: edges)
            Timeline.beatsFollow(from: start, to: &p)
            return r
        }
    }

    /// A change that the person's hand didn't make: a file is ready, an agent did something. In the middle of a drag it goes in before
    /// the drag, which goes on as if it had always been there. `change` runs twice then, so it must not add up anything outside.
    /// It also says what it did, for the Undo menu.
    @discardableResult
    func meanwhile<R>(who: String? = nil, _ change: (inout Project) throws -> (R, String)) rethrows -> R? {
        guard let before = project else { return nil }
        var p = before
        let (r, name) = try change(&p)
        // (Beats that an agent has looked for once more are the same ones, with other ids.)
        guard !p.isSaved(as: before) else { return r }
        if let who { p.note(who, name); glow(from: before, to: p) }
        if let start = base, var own = done.last {
            var b = start
            // Both times it gives out the same ids.
            b.counter = before.counter
            if (try? change(&b)) != nil, !b.isSaved(as: start) {
                if let who { b.note(who, name) }
                own.name = name; own.who = who
                done[done.count - 1].before = b
                done.insert(own, at: done.count - 1)
                base = b
                redoable = []
                take(p)
                return r
            }
        }
        // It has to do with what is being dragged: that ends here.
        breakGesture()
        record(step(name, who, before))
        take(p)
        return r
    }

    /// Changes the composition on the timeline.
    @discardableResult
    func editComp<R>(_ name: String, gesture: String? = nil, _ change: (inout Comp) throws -> R) rethrows -> R? {
        let id = compID
        return try edit(name, gesture: gesture) { p in try p.edit(id, change) } ?? nil
    }

    /// Changes one clip.
    func editClip(_ id: ID, _ name: String, gesture: String? = nil, _ change: (inout Clip) -> Void) {
        editComp(name, gesture: gesture) { c in if let i = c.index(id) { change(&c.clips[i]) } }
    }

    /// What Escape gives up before anything else: set by a view while something is dragged there.
    @ObservationIgnored var giveUp: (@MainActor () -> Void)?

    func endGesture() {
        // Back where it began: as if nothing had happened.
        if let b = base, let p = project, p.same(as: b), !done.isEmpty { done.removeLast(); undone = redoable }
        gesture = nil; base = nil; redoable = []; broken = nil
        if player.playing { player.refresh() }
    }
    /// Another change comes in between: what was dragged so far stays, and what is left of the drag does nothing.
    private func breakGesture() {
        guard let g = gesture else { return }
        endGesture()
        broken = (g, CACurrentMediaTime())
    }
    /// Counts the gestures that were given up, so that the rest of such a drag does nothing.
    @ObservationIgnored private(set) var givenUp = 0
    /// Gives a gesture up: everything is as it was before it (Escape during a drag).
    func cancelGesture() {
        broken = nil
        guard gesture != nil, let b = base else { return }
        givenUp += 1
        undone = redoable
        gesture = nil; base = nil; redoable = []
        let s = done.popLast()
        take(b)
        if let s { reselect(s) }
    }

    private func take(_ p: Project) {
        var p = p
        p.modified = Date()
        // An id that was given out is never given out again, or an agent could take a new clip for the one it made before Undo.
        p.counter = max(p.counter, project?.counter ?? 0)
        project = p
        revision += 1
        checkToast()
        ChimeraFX.prepare(p, at: player.time)
        prune()
        saveSoon()
        player.refresh()
    }

    /// What has become of files on disk is written down in every version of the project: Undo has nothing to do with it.
    func learn(_ facts: [MediaItem]) {
        guard let now = project else { return }
        let new = Dictionary(facts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), was = Dictionary(now.media.map { ($0.id, $0.path) }, uniquingKeysWith: { a, _ in a })
        func told(_ p: Project) -> Project {
            var p = p
            for i in p.media.indices { if let n = new[p.media[i].id], p.media[i].path == was[n.id] { p.media[i] = p.media[i].playing(n) } }
            return p
        }
        func told(_ list: [Step]) -> [Step] { list.map { var s = $0; s.before = told(s.before); return s } }
        (done, undone, redoable, base) = (told(done), told(undone), told(redoable), base.map(told))
        take(told(now))
    }

    func undo() { step(from: \.done, to: \.undone, "Undid") }
    func redo() { step(from: \.undone, to: \.done, "Redid") }

    private func step(from: ReferenceWritableKeyPath<AppModel, [Step]>, to: ReferenceWritableKeyPath<AppModel, [Step]>, _ word: String) {
        breakGesture()
        guard let now = project, let s = self[keyPath: from].popLast() else { return }
        // Both ways show where the change was made.
        let here = compID
        trail = s.trail
        var back = step(s.name, s.who, now)
        back.playhead = s.led ?? s.playhead
        back.led = s.led.map { _ in s.playhead }
        self[keyPath: to].append(back)
        take(s.before)
        if compID != here { timeline.fit(0, max(5, comp.duration)); player.seek(s.playhead) } else if let t = s.led, abs(player.time - t) < comp.frame / 2 { player.seek(s.playhead) }
        reselect(s)
        say(s.who.map { "\(word) \(s.name) by \($0)" } ?? "\(word) \(s.name)")
    }

    /// A change that takes the playhead along: undone, it brings it back, unless somebody has moved it since.
    func leading<R>(to place: () -> Double?, _ change: () -> R) -> R {
        let before = steps, r = change()
        if let t = place() {
            if steps != before, !done.isEmpty { done[done.count - 1].led = t }
            player.seek(t)
        }
        return r
    }

    /// What was selected at a step is selected again.
    private func reselect(_ s: Step) {
        change(\.selection, s.selection); change(\.lead, s.lead); change(\.keys, s.keys)
        change(\.transition, s.transition); change(\.marker, s.marker); change(\.effect, s.effect); change(\.mask, s.mask)
        prune()
    }

    /// Sets what is different. Setting the same once more would wake everything that shows it.
    private func change<V: Equatable>(_ p: ReferenceWritableKeyPath<AppModel, V>, _ v: V) { if self[keyPath: p] != v { self[keyPath: p] = v } }

    /// Lets go of selected things that are gone, and of what is inside clips that are locked now.
    private func prune() {
        change(\.trail, trail.filter { project?.comp($0) != nil })
        let c = comp, ids = Set(c.clips.map(\.id))
        for k in StudioWindow.windows.keys where project?.comps.contains(where: { $0.clip(k) != nil }) != true { StudioWindow.close(k) }
        if !selection.isSubset(of: ids) { selection.formIntersection(ids) }
        if let l = lead, !ids.contains(l) { lead = selection.first }
        let free = { (id: ID?) in c.clip(id).flatMap { self.isLocked($0) ? nil : $0 } }
        if effect != nil || mask != nil {
            let k = free(lead)
            if let e = effect, k?.effect(e) == nil { effect = nil }
            if let m = mask, k?.mask(m) == nil { mask = nil }
        }
        if let t = transition { let k = free(t.clip); if (t.atStart ? k?.transitionIn : k?.transitionOut) == nil { transition = nil } }
        if let m = marker, !c.markers.contains(where: { $0.id == m }) { marker = nil }
        if !keys.isEmpty {
            var props: [PropRef: Prop] = [:]
            for r in Set(keys.map(\.prop)) { props[r] = free(r.clip)?.stored(r) }
            let there = keys.filter { props[$0.prop]?.keyIndex(at: $0.t) != nil }
            if there.count < keys.count { keys = there }
        }
        // (Clips of the other compositions stay open for when one comes back to them.)
        if !timeline.opened.isSubset(of: ids) { timeline.opened.formIntersection(project?.comps.flatMap(\.clips).map(\.id) ?? []) }
    }

    /// Takes over a whole new version that someone else made, as an undo step with their name.
    func received(from who: String, _ name: String, _ p: Project) {
        guard let before = project, before.id == p.id, !p.same(as: before) else { return }
        breakGesture()
        record(step(name, who, before))
        take(p)
        glow(from: before, to: p)
    }

    /// Clips that someone else changed glow for a moment.
    private func glow(from before: Project, to p: Project) {
        let now = Date()
        for c in p.comps { for id in before.comp(c.id).map(c.changed) ?? Set(c.clips.map(\.id)) { glowing[id] = now } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in MainActor.assumeIsolated { self?.glowing = self?.glowing.filter { $0.value > now } ?? [:] } }
    }

    // MARK: Selecting

    /// Called before something else is selected (by an agent, too): a value that is being typed goes to what it was typed for.
    @ObservationIgnored var leaving: @MainActor () -> Void = {}

    /// Clips are selected by themselves: an effect, a mask or a marker that was worked on isn't meant any more.
    func select(_ id: ID?, extending: Bool = false) {
        leaving()
        letGo()
        guard let id else { if !extending { clearSelection() }; return }
        if extending {
            if selection.contains(id) { selection.remove(id); if lead == id { lead = selection.first } } else { selection.insert(id); lead = id }
        } else { change(\.selection, [id]); change(\.lead, id) }
    }
    /// Of everything but clips.
    private func letGo() { change(\.edge, nil); change(\.transition, nil); change(\.marker, nil); change(\.keys, []); change(\.effect, nil); change(\.mask, nil) }

    func select(_ ids: Set<ID>, lead l: ID? = nil) {
        leaving()
        letGo()
        change(\.selection, ids)
        change(\.lead, l ?? leader(ids))
        prune()
    }
    /// The one of these clips that leads: the one that does already, or else the first. Of pictures and sounds together a picture does: there is more to set.
    func leader(_ ids: Set<ID>) -> ID? {
        if let l = lead, ids.contains(l) { return l }
        let all = comp.clips.lazy.filter { ids.contains($0.id) }
        return (all.first { $0.kind.isVisual } ?? all.first)?.id
    }

    func select(transition t: TransitionRef?) { clearSelection(); transition = t }
    func select(marker m: ID?) { clearSelection(); marker = m }

    func clearSelection() {
        leaving()
        letGo()
        change(\.selection, []); change(\.lead, nil)
    }

    // MARK: Nested compositions

    /// The clips that nested compositions were opened from.
    @ObservationIgnored private var doors: [ID: ID] = [:]

    /// Into a nested composition. The playhead stays on the same picture, when it was on the clip that plays it.
    func enter(_ comp: ID) {
        guard project?.comp(comp) != nil, comp != compID else { return }
        player.pause()
        let t = player.time, clips = self.comp.clips.filter { $0.comp == comp }
        let door = clips.first { $0.id == lead } ?? clips.first { $0.contains(t) } ?? clips.first
        let inside = door.map { evaluator.sourceTime($0, at: $0.contains(t) ? t - $0.start : 0) } ?? t
        doors[comp] = door?.id
        clearSelection()
        trail.append(comp)
        checkToast()
        timeline.fit(0, max(5, self.comp.duration))
        player.seek(min(max(0, inside), max(0, self.comp.duration - self.comp.frame)))
        player.refresh()
    }

    /// Back out, to the `level`th composition (0 is the main one). The playhead stays on the same picture, and the clip that shows it is selected.
    func leave(to level: Int) {
        guard level < trail.count else { return }
        leaving()
        player.pause()
        var t = player.time, door: Clip?
        while trail.count > level {
            let inner = trail.removeLast(), clips = comp.clips.filter { $0.comp == inner }
            door = clips.first { $0.id == doors[inner] } ?? clips.first
            if let k = door { t = place(k, showing: t) }
        }
        clearSelection()
        if let k = door { select(k.id) }
        checkToast()
        timeline.fit(0, max(5, comp.duration))
        player.seek(min(t, comp.duration))
        player.refresh()
    }

    /// When a clip shows the moment `s` of what it plays.
    private func place(_ k: Clip, showing s: Double) -> Double {
        var x = (s - k.sourceIn) / max(0.001, k.speed)
        if k.reversed { x = k.duration - x }
        if k.props["timeRemap"]?.isAnimated ?? false {
            // This can't be turned around: the nearest of its frames is looked for.
            let step = max(comp.frame, k.duration / 2000), e = evaluator
            x = stride(from: 0, to: k.duration, by: step).map { ($0, abs(e.sourceTime(k, at: $0) - s)) }.min { $0.1 < $1.1 }?.0 ?? 0
        }
        return comp.snapToFrame(k.start + min(max(0, x), max(0, k.duration - comp.frame)))
    }

    // MARK: Values at the playhead

    @ObservationIgnored private var evaluating: (revision: Int, comp: ID, e: Evaluator)?
    /// Works out properties of the composition on the timeline.
    var evaluator: Evaluator {
        let rev = revision
        if let c = evaluating, c.revision == rev, c.comp == compID { return c.e }
        let p = project ?? Project(id: "nothing", name: ""), id = compID, sound = mixer
        let e = Evaluator(project: p, comp: comp, sound: { sound.loudness(p, comp: $0, at: $1) })
        evaluating = (rev, id, e)
        return e
    }

    /// Seconds from the start of a clip to the playhead, kept inside the clip.
    func localTime(_ k: Clip) -> Double { (player.calm - k.start).clamped(0, max(0, k.duration)) }

    /// What a property is at the playhead (or at a time in its clip).
    func value(_ r: PropRef, at t: Double? = nil) -> Value {
        guard let k = comp.clip(r.clip), let s = k.spec(r) else { return .number(0) }
        return evaluator.value(k.stored(r), s, clip: k, at: t ?? localTime(k), key: k.key(r))
    }

    /// What a property is like on this clip: which moment of the source shows goes from its start to its end, not over all the hours one could be long.
    func spec(_ r: PropRef, of k: Clip) -> ParamSpec? {
        guard let s = k.spec(r) else { return nil }
        guard r == PropRef(k.id, ClipProps.timeRemap.id), let p = project, let long = Timeline.sourceLength(k, in: p), long > 0 else { return s }
        return ParamSpec(id: s.id, name: s.name, kind: s.kind, def: s.def, range: s.range, slider: 0...long, unit: s.unit, help: s.help, group: s.group)
    }
}
