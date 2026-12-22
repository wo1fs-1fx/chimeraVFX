import AppKit
import Foundation
import Observation
import VFXAgent
import VFXCore
import VFXRender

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
    let palette = CommandList()
    let tour = Tour()

    init() {
        player = Player(media: media, mixer: mixer, subjects: subjects)
        player.model = self
        start.model = self
        exports.model = self
        palette.model = self
        tour.model = self
    }

    // MARK: The project

    /// nil while the start screen shows.
    private(set) var project: Project?
    /// Goes up with every change.
    private(set) var revision = 0
    /// Compositions opened inside one another; the last one is on the timeline. Empty for the main one.
    private(set) var trail: [ID] = []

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
    var transition: TransitionRef?
    var marker: ID?
    /// The effect and the mask being worked on, within the lead clip.
    var effect: ID?
    var mask: ID?

    var clip: Clip? { comp.clip(lead) }
    var clips: [Clip] { comp.clips.filter { selection.contains($0.id) } }

    // MARK: Messages

    struct Toast: Equatable {
        struct Button { let title: String; let run: @MainActor () -> Void }
        let text: String
        let bad: Bool
        let id: Int
        var buttons: [Button] = []
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }
    private(set) var toast: Toast?
    /// The pointer is on the message: it stays.
    var toastHeld = false
    /// What the renderer couldn't draw as it should, by clip or effect.
    var problems: [ID: String] = [:]
    /// Clips an agent changed a moment ago: they glow.
    private(set) var glowing: [ID: Date] = [:]
    @ObservationIgnored private var toasts = 0
    /// Files being looked at before they appear in the project.
    var importing = 0

    /// A short message at the bottom of the window, with buttons for what one may want to do next ("Undo", "Show in Finder").
    func say(_ text: String, bad: Bool = false, _ buttons: [Toast.Button] = []) {
        toasts += 1
        let t = Toast(text: text, bad: bad, id: toasts, buttons: buttons)
        toast = t
        toastHeld = false
        endToast(t, after: buttons.isEmpty ? (bad ? 6 : 3) : 9)
    }

    func endToast() { toast = nil; toastHeld = false }
    private func endToast(_ t: Toast, after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in MainActor.assumeIsolated {
            guard let self, self.toast == t else { return }
            if self.toastHeld { self.endToast(t, after: 1) } else { self.endToast() }
        } }
    }

    /// Runs something that can fail and says why when it does.
    func attempt(_ work: () throws -> Void) { do { try work() } catch { say("\(error.localizedDescription)", bad: true) } }

    // MARK: Opening and saving

    func open(_ id: ID) { attempt { open(try store.load(id)) } }

    func open(_ p: Project) {
        guard saveNow() else { return }
        player.pause()
        project = p
        revision += 1
        trail = []
        undone = []; done = []; gesture = nil
        clearSelection()
        problems = [:]
        timeline.opened = []
        player.seek(0)
        timeline.fit(0, max(10, comp.duration))
        Saved.set("lastProject", p.id)
        player.refresh()
        let odd = store.remarks(p.id)
        if let first = odd.first { say("This file has mistakes: \(first)\(odd.count > 1 ? " (and \(odd.count - 1) more)" : ""). It is kept in the trash folder as it was when you change it.", bad: true) }
    }

    /// Back to the start screen.
    func close() {
        guard saveNow() else { return }
        player.pause()
        project = nil
        trail = []
        clearSelection()
        Saved.set("lastProject", nil)
    }

    @discardableResult
    func create(_ name: String, width: Int, height: Int, fps: Double) -> Project {
        let p = Project(id: store.freeID(name), name: name, width: width, height: height, fps: fps)
        attempt { try store.save(p) }
        open(p)
        return p
    }

    @ObservationIgnored private var saving: DispatchWorkItem?
    @ObservationIgnored private let disk = DispatchQueue(label: "vfx.save", qos: .userInitiated)
    private(set) var unsaved = false

    private func saveSoon(after s: Double = 0.8) {
        unsaved = true
        saving?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saving = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// Writes projects, on the disk's queue only.
    private final class Writer: @unchecked Sendable {
        /// Set until a project was written again.
        private(set) var failed = false
        func write(_ p: Project, _ store: ProjectStore) -> Error? { do { try store.save(p); failed = false; return nil } catch { failed = true; return error } }
    }
    @ObservationIgnored private let writer = Writer()
    /// The message that says the project isn't saved.
    @ObservationIgnored private var complaint: Toast?

    /// Writes what has changed. False when that failed: then it says why, and the work is only here still.
    @discardableResult func saveNow() -> Bool {
        saving?.cancel(); saving = nil
        // (One that was being written until now may have failed, too.)
        if disk.sync(execute: { [writer] in writer.failed }) { unsaved = true }
        guard unsaved, let p = project else { return true }
        unsaved = false
        return settle(disk.sync { [writer, store] in writer.write(p, store) }, p.id)
    }

    private func save() {
        saving = nil
        guard unsaved, let p = project else { return }
        unsaved = false
        disk.async { [weak self, writer, store] in
            let e = writer.write(p, store)
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.settle(e, p.id) } }
        }
    }

    private func settle(_ e: Error?, _ id: ID) -> Bool {
        guard let e else {
            if let c = complaint { complaint = nil; if toast == c { endToast() } }
            return true
        }
        guard let p = project, p.id == id else { return false }
        unsaved = true
        // Somebody else saved it since it was read here: both versions stay, theirs on screen and this one an undo away.
        if e is ProjectChanged, let theirs = try? store.load(id) { takeOver(theirs); return false }
        let m = e.localizedDescription, why = m.contains("No space left") ? "The disk is full." : (m.contains("denied") || m.contains("not permitted") || m.contains("Read-only") ? "Its folder can't be changed." : m)
        say("“\(p.name)” is not saved. \(why)", bad: true)
        complaint = toast
        // A disk gets room again, or comes back.
        if saving == nil { saveSoon(after: 15) }
        return false
    }

    // MARK: Changing things

    struct Step { let name: String; let who: String?; let before: Project; let selection: Set<ID>; let lead: ID?; let keys: Set<KeyRef>; let trail: [ID]; let playhead: Double }
    private(set) var done: [Step] = []
    private(set) var undone: [Step] = []
    /// A drag or slider move in progress: its many small changes become one undo step.
    @ObservationIgnored private(set) var gesture: String?
    /// The project as it was when the gesture began. Drags work out their result from this, not from the last small step.
    @ObservationIgnored private(set) var base: Project?

    /// Every change goes through here. Changes with the same `gesture` are one undo step until `endGesture()`.
    @discardableResult
    func edit<R>(_ name: String, gesture g: String? = nil, who: String? = nil, _ change: (inout Project) throws -> R) rethrows -> R? {
        guard let before = project else { return nil }
        var p = before
        let r = try change(&p)
        guard p != before else { return r }
        if g == nil || g != gesture {
            done.append(Step(name: name, who: who, before: before, selection: selection, lead: lead, keys: keys, trail: trail, playhead: player.time))
            if done.count > 300 { done.removeFirst(done.count - 300) }
            gesture = g
            base = g == nil ? nil : before
        }
        undone = []
        take(p)
        return r
    }

    /// Like `edit`, for drags: `change` always starts from the project as it was before the gesture.
    @discardableResult
    func drag<R>(_ name: String, _ g: String, _ change: (inout Project) throws -> R) rethrows -> R? {
        let from = gesture == g ? base : nil
        return try edit(name, gesture: g) { p in
            if let from { p = from }
            return try change(&p)
        }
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

    func endGesture() { gesture = nil; base = nil }
    /// Counts the gestures that were given up, so that the rest of such a drag does nothing.
    @ObservationIgnored private(set) var givenUp = 0
    /// Gives a gesture up: everything is as it was before it (Escape during a drag).
    func cancelGesture() {
        guard gesture != nil, let b = base else { return }
        givenUp += 1
        endGesture()
        if !done.isEmpty { done.removeLast() }
        take(b)
    }

    private func take(_ p: Project) {
        var p = p
        p.modified = Date()
        project = p
        revision += 1
        prune()
        saveSoon()
        player.refresh()
    }

    func undo() { step(from: \.done, to: \.undone, "Undid") }
    func redo() { step(from: \.undone, to: \.done, "Redid") }

    private func step(from: ReferenceWritableKeyPath<AppModel, [Step]>, to: ReferenceWritableKeyPath<AppModel, [Step]>, _ word: String) {
        endGesture()
        guard let now = project, let s = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(Step(name: s.name, who: s.who, before: now, selection: selection, lead: lead, keys: keys, trail: trail, playhead: player.time))
        trail = s.trail
        take(s.before)
        selection = s.selection
        lead = s.lead
        keys = s.keys
        prune()
        say(s.who.map { "\(word) \(s.name) by \($0)" } ?? "\(word) \(s.name)")
    }

    /// Lets go of selected things that are gone.
    private func prune() {
        trail = trail.filter { project?.comp($0) != nil }
        let c = comp, ids = Set(c.clips.map(\.id))
        if !selection.isSubset(of: ids) { selection.formIntersection(ids) }
        if let l = lead, !ids.contains(l) { lead = selection.first }
        if let k = clip {
            if let e = effect, k.effect(e) == nil { effect = nil }
            if let m = mask, k.mask(m) == nil { mask = nil }
        } else { effect = nil; mask = nil }
        if let t = transition { let k = c.clip(t.clip); if (t.atStart ? k?.transitionIn : k?.transitionOut) == nil { transition = nil } }
        if let m = marker, !c.markers.contains(where: { $0.id == m }) { marker = nil }
        if !keys.isEmpty { keys = keys.filter { r in c.clip(r.prop.clip)?.stored(r.prop)?.keyIndex(at: r.t) != nil } }
        if !timeline.opened.isSubset(of: ids) { timeline.opened.formIntersection(ids) }
    }

    /// Shows a change an agent made: keeps it as an undo step with the agent's name, and lets the clips glow for a moment.
    func received(from who: String, _ name: String, _ p: Project) {
        guard let before = project, before.id == p.id, p != before else { return }
        endGesture()
        done.append(Step(name: name, who: who, before: before, selection: selection, lead: lead, keys: keys, trail: trail, playhead: player.time))
        undone = []
        let old = Dictionary(before.comps.flatMap(\.clips).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let changed = p.comps.flatMap(\.clips).filter { old[$0.id] != $0 }.map(\.id)
        take(p)
        let now = Date()
        for id in changed { glowing[id] = now }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in MainActor.assumeIsolated { self?.glowing = self?.glowing.filter { $0.value > now } ?? [:] } }
    }

    // MARK: Selecting

    func select(_ id: ID?, extending: Bool = false) {
        transition = nil; marker = nil; keys = []
        guard let id else { if !extending { clearSelection() }; return }
        if extending {
            if selection.contains(id) { selection.remove(id); if lead == id { lead = selection.first } } else { selection.insert(id); lead = id }
        } else {
            selection = [id]; lead = id
        }
        if effect != nil || mask != nil { prune() }
    }

    func select(_ ids: Set<ID>, lead l: ID? = nil) {
        transition = nil; marker = nil; keys = []
        selection = ids
        lead = l ?? (lead.flatMap { ids.contains($0) ? $0 : nil } ?? comp.clips.first { ids.contains($0.id) }?.id)
        prune()
    }

    func select(transition t: TransitionRef?) { clearSelection(); transition = t }
    func select(marker m: ID?) { clearSelection(); marker = m }

    func clearSelection() {
        if !selection.isEmpty { selection = [] }
        lead = nil; keys = []; transition = nil; marker = nil; effect = nil; mask = nil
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
        doors[comp] = door?.id
        clearSelection()
        trail.append(comp)
        timeline.fit(0, max(5, self.comp.duration))
        let inside = door.map { $0.sourceTime(at: $0.contains(t) ? t - $0.start : 0) } ?? t
        player.seek(min(max(0, inside), max(0, self.comp.duration - self.comp.frame)))
        player.refresh()
    }

    /// Back out, to the `level`th composition (0 is the main one). The playhead stays on the same picture, and the clip that shows it is selected.
    func leave(to level: Int) {
        guard level < trail.count else { return }
        player.pause()
        var t = player.time, door: Clip?
        while trail.count > level {
            let inner = trail.removeLast(), clips = comp.clips.filter { $0.comp == inner }
            door = clips.first { $0.id == doors[inner] } ?? clips.first
            if let k = door { t = place(k, showing: t) }
        }
        clearSelection()
        if let k = door { select(k.id) }
        timeline.fit(0, max(5, comp.duration))
        player.seek(min(t, comp.duration))
        player.refresh()
    }

    /// When a clip shows the moment `s` of what it plays.
    private func place(_ k: Clip, showing s: Double) -> Double {
        var x = (s - k.sourceIn) / max(0.001, k.speed)
        if k.reversed { x = k.duration - x }
        if let r = k.props["timeRemap"], !r.keys.isEmpty {
            // This can't be turned around: the nearest of its frames is looked for.
            let step = max(comp.frame, k.duration / 2000)
            x = stride(from: 0, to: k.duration, by: step).min { abs(k.sourceTime(at: $0) - s) < abs(k.sourceTime(at: $1) - s) } ?? 0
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
        let e = Evaluator(project: p, comp: comp, loudness: { sound.loudness(p, comp: id, at: $0) })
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
}
