import AppKit
import Observation
import VFXCore

/// What the curve editor shows and how. Its list, its strip, its graph and the panel with the eases share it.
@MainActor @Observable
final class CurveState {
    @ObservationIgnored let model: AppModel
    @ObservationIgnored let cache = TrackCache()
    @ObservationIgnored private var sweep: Timer?

    init(_ model: AppModel) {
        self.model = model
        /// Works something out again after every change of what it follows from, and takes it over when it came out different.
        func settle<T: Equatable>(_ place: ReferenceWritableKeyPath<CurveState, T>, _ read: @escaping (CurveState) -> T) -> Watcher {
            var new: T?
            return Watcher({ [weak self] in new = self.flatMap { $0.model.panels.showCurves ? read($0) : nil } }, then: { [weak self] in
                if let self, let new, self[keyPath: place] != new { self[keyPath: place] = new }
            })
        }
        var open: ID?
        watchers = [
            settle(\.rows) { $0.readRows() }, settle(\.numbers) { $0.readNumbers() }, settle(\.easing) { $0.readEase() },
            Watcher({ open = model.project?.id }, then: { [weak self] in self?.meet(open) }),
        ]
    }
    @ObservationIgnored private var watchers: [Watcher] = []

    /// The project all of this is about. In another one the same ids are other things.
    @ObservationIgnored private var home: ID?
    private func meet(_ id: ID?) {
        guard id != home else { return }
        home = id
        cache.clear()
        hidden = []; parts = [:]; active = nil
    }

    // What the parts around the graph show: the list, the numbers in the strip, the ease in the pad. They only work again when it is something
    // else than before, so that dragging in the graph stays light.
    private(set) var rows: [CurveList.Group] = []
    private(set) var numbers: CurveNumbers?
    private(set) var easing = EaseFacts()

    /// The property in front, as chosen: its lines are bright, and the scale counts in its units.
    var active: PropRef?
    /// Lines switched off in the list.
    var hidden: Set<CurveID> = []
    /// Which dimensions of a selected keyframe are meant when it isn't all of them: x without y, for example.
    var parts: [KeyRef: Set<Int>] = [:]
    /// The scale follows what shows, until someone scrolls or zooms it by hand.
    var fitting = true
    /// Draws every property in a range of its own, so small movements show next to large ones. Otherwise one scale counts for all.
    var normalized = Saved.bool("curvesNormalized", true) { didSet { Saved.set("curvesNormalized", normalized) } }
    /// The speed goes faintly along with the value, and the value with the speed.
    var both = Saved.bool("curvesBoth", true) { didSet { Saved.set("curvesBoth", both) } }
    /// The panel with the eases.
    var showEases = Saved.bool("curvesEases", true) { didSet { Saved.set("curvesEases", showEases) } }
    /// The ease under the pointer: tried out in the viewer and drawn in the graph, without changing anything.
    private(set) var trying: EaseCurve?
    /// The eases someone has saved.
    var saved = SavedEase.load() { didSet { SavedEase.store(saved) } }
    /// The saved ease whose name is being typed.
    var naming: Int?
    /// How many gestures had been given up when a drag in the pad began.
    @ObservationIgnored var shaping = 0
    /// Where a drag in the time field began.
    @ObservationIgnored var timing: (keys: Set<KeyRef>, time: Double)?
    /// Goes up to ask the graph to show all keyframes from left to right.
    private(set) var framings = 0
    func frameKeys() { framings += 1 }
    /// Goes up when something was tried that needs separate x and y: the strip points out the button for it.
    private(set) var hints = 0
    func hint() { hints += 1 }

    var speed: Bool {
        get { model.panels.curvesSpeed }
        set { model.panels.curvesSpeed = newValue; fitting = true }
    }

    // MARK: What shows

    /// More properties than this can't be told apart, and nobody scrolls through them.
    static let most = 60

    /// The properties in the list: the chosen ones, or the animated ones of the clip that is worked on and those of the selected keyframes.
    var shown: [PropRef] { listed.shown }

    /// All that the list follows from.
    private struct Origin: Equatable { let revision: Int, project: ID?, comp: ID, lead: ID?, keys: Set<KeyRef>, chosen: Set<PropRef> }
    @ObservationIgnored private var kept: (from: Origin, shown: [PropRef], picked: Set<PropRef>)?

    /// The properties in the list, and which of all properties have selected keyframes. Everything here asks for it after a change, so it is
    /// only worked out once.
    private var listed: (shown: [PropRef], picked: Set<PropRef>) {
        let o = Origin(revision: model.revision, project: model.project?.id, comp: model.compID, lead: model.lead, keys: model.keys, chosen: model.timeline.curves)
        if let k = kept, k.from == o { return (k.shown, k.picked) }
        let c = model.comp, picked = Set(o.keys.map(\.prop)), chosen = o.chosen.filter { c.clip($0.clip)?.spec($0) != nil }
        let list = sorted(chosen.isEmpty ? picked.union(model.clip?.animated ?? []) : chosen, c)
        kept = (o, list, picked)
        return (list, picked)
    }

    /// Clip by clip, the one worked on first, each in the inspector's order.
    private func sorted(_ set: Set<PropRef>, _ c: Comp) -> [PropRef] {
        if set.count < 2 { return Array(set) }
        let ids = Set(set.map(\.clip)), lead = model.lead
        let clips = c.clips.filter { ids.contains($0.id) }.sorted { ($0.id == lead ? 0 : 1, $0.start, $0.lane) < ($1.id == lead ? 0 : 1, $1.start, $1.lane) }
        var out: [PropRef] = []
        for k in clips {
            let own = set.filter { $0.clip == k.id }
            out += k.settings.filter(own.contains)
            if out.count >= CurveState.most { break }
        }
        return Array(out.prefix(CurveState.most))
    }

    /// The property in front: the chosen one while it shows, unless keyframes of others are selected and none of its own.
    var front: PropRef? {
        let (s, picked) = listed, a = active.flatMap { s.contains($0) ? $0 : nil }
        if picked.isEmpty { return a ?? s.first }
        if let a, picked.contains(a) { return a }
        return s.first(where: picked.contains) ?? a ?? s.first
    }

    func track(_ r: PropRef) -> CurveTrack? { model.comp.clip(r.clip).map { cache.track(r, $0) } }

    func locked(_ r: PropRef) -> Bool { model.comp.clip(r.clip).map(model.isLocked) ?? true }

    // MARK: Showing and hiding

    func isHidden(_ r: PropRef, _ dims: Int) -> Bool { (0..<dims).allSatisfy { hidden.contains(CurveID(prop: r, dim: $0)) } }

    /// The switch in the list. `only` hides everything else, or shows all again.
    func toggle(_ r: PropRef, _ dims: [Int], only: Bool = false) {
        let mine = Set(dims.map { CurveID(prop: r, dim: $0) })
        guard only else { if mine.isSubset(of: hidden) { hidden.subtract(mine) } else { hidden.formUnion(mine) }; return }
        let all = Set(shown.flatMap { r in (0..<(track(r)?.dims ?? 1)).map { CurveID(prop: r, dim: $0) } })
        hidden = all.subtracting(mine) == hidden.intersection(all) ? hidden.subtracting(all) : all.subtracting(mine)
    }

    // MARK: Selected keyframes

    /// The dimensions of a selected keyframe that are worked on.
    func dims(_ k: KeyRef, of n: Int) -> Set<Int> { parts[k] ?? Set(0..<n) }

    /// Selects keyframes, some of them only in part.
    func pick(_ list: [KeyRef: Set<Int>], adding: Bool = false) {
        var keys = adding ? model.keys : [], parts = adding ? self.parts.filter { model.keys.contains($0.key) } : [:]
        for (k, d) in list {
            let n = track(k.prop)?.dims ?? 1, now = keys.contains(k) ? (parts[k] ?? Set(0..<n)) : []
            keys.insert(k)
            parts[k] = now.union(d).count < n ? now.union(d) : nil
        }
        if self.parts != parts { self.parts = parts }
        if model.keys != keys { model.keys = keys }
    }

    /// Lets go of keyframes, or of some of their dimensions.
    func unpick(_ k: KeyRef, _ d: Set<Int>) {
        let left = dims(k, of: track(k.prop)?.dims ?? 1).subtracting(d)
        if left.isEmpty { model.keys.remove(k); parts[k] = nil } else { parts[k] = left }
    }

    func pickAll(_ r: PropRef, adding: Bool = false) {
        guard let t = track(r) else { return }
        pick(Dictionary(t.prop.keys.map { (KeyRef(r, $0.t), Set(0..<t.dims)) }, uniquingKeysWith: { a, _ in a }), adding: adding)
    }

    // MARK: What the eases are for

    /// A move from one keyframe to the next, or of some of its dimensions: y without x, once they are separated.
    struct Move: Hashable { var prop: PropRef; var index: Int; var dims: Set<Int>? }

    /// The moves the panel with the eases works on: between the selected keyframes, or the one under the playhead of the property in front.
    var moves: [Move] {
        if model.keys.isEmpty {
            guard let r = front, !locked(r), let k = model.comp.clip(r.clip), let t = track(r), let i = t.prop.segment(at: model.player.calm - k.start) else { return [] }
            return [Move(prop: r, index: i)]
        }
        // Asked for once: with thousands of keyframes it takes a moment.
        let front = front
        return model.keyGroups.flatMap { g -> [Move] in
            guard !locked(g.prop), let t = track(g.prop), t.prop.keys.count > 1 else { return [] }
            return AppModel.moves(g.indexes, of: t.prop.keys.count).map { Move(prop: g.prop, index: $0, dims: part(g.prop, t, $0, $0 + 1)) }
        }.sorted { ($0.prop == front ? 0 : 1, $0.index) < ($1.prop == front ? 0 : 1, $1.index) }
    }

    /// The dimensions that are selected of some keyframes, where each has a curve of its own. nil when it's all of them.
    private func part(_ r: PropRef, _ t: CurveTrack, _ list: Int...) -> Set<Int>? {
        guard !parts.isEmpty, !t.path, t.dims > 1 else { return nil }
        let own = list.compactMap { parts[KeyRef(r, t.prop.keys[$0].t)] }
        guard let first = own.first else { return nil }
        let both = own.reduce(first) { $0.intersection($1) }
        return both.isEmpty || both.count == t.dims ? nil : both
    }

    /// True while only some dimensions of the selected keyframes are meant, and they have eases of their own.
    var inPart: Bool { !parts.isEmpty && model.keyGroups.contains { g in track(g.prop).map { t in g.indexes.contains { part(g.prop, t, $0) != nil } } ?? false } }
}

// MARK: - Trying eases out

extension CurveState {
    /// Shows in the viewer what the moves would feel like with an ease, again and again until the pointer leaves it (nil).
    func tryOut(_ e: EaseCurve?) {
        sweep?.invalidate()
        sweep = nil
        let list = e == nil ? [] : moves
        guard let e, let span = span(list) else {
            if trying != nil { trying = nil; model.player.tryOut(nil); model.player.peek(nil) }
            return
        }
        trying = e
        model.player.tryOut { c in AppModel.change(&c, list) { p, m, path in p.setCurve(m.index, e, path: path, dims: m.dims) } }
        guard !model.player.playing else { return }
        model.player.peek(span.lowerBound)
        // A short rest at both ends, so the start and the landing can be seen.
        let began = CACurrentMediaTime(), rest = 0.25, len = max(span.upperBound - span.lowerBound, model.comp.frame)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let x = (CACurrentMediaTime() - began).truncatingRemainder(dividingBy: len + 2 * rest) - rest
                self?.model.player.peek(span.lowerBound + x.clamped(0, len))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        sweep = t
    }

    /// From when to when in the composition: the moves of the property in front.
    private func span(_ list: [Move]) -> ClosedRange<Double>? {
        guard let r = list.first?.prop, let k = model.comp.clip(r.clip), let p = track(r)?.prop else { return nil }
        let mine = list.filter { $0.prop == r }.map(\.index)
        guard let a = mine.min(), let b = mine.max(), p.keys.indices.contains(b + 1) else { return nil }
        return k.start + p.keys[a].t...k.start + p.keys[b + 1].t
    }

    /// The ease of a move.
    func shape(_ m: Move) -> EaseShape? { track(m.prop).flatMap { $0.nature == .switching || m.index + 1 >= $0.prop.keys.count ? nil : EaseShape($0.prop, m.index, path: $0.path, dims: m.dims) } }

    /// The ready-made or saved ease that it is: what it is called, and its tile.
    func known(_ e: EaseShape) -> (tile: String, name: String)? {
        if let n = e.named { return (n.id, n.name) }
        return saved.first { $0.curve.map { EaseShape($0).isNear(e) } ?? false }.map { ($0.tile, $0.name) }
    }

    /// Keeps the ease of the first move. Its name can be typed right away.
    func saveEase() {
        guard let m = moves.first, let e = shape(m) else { return }
        if let k = known(e) { model.say("\(k.name) is there already."); return }
        var n = 1
        while saved.contains(where: { $0.name == "Ease \(n)" }) { n += 1 }
        let new = SavedEase(name: "Ease \(n)", code: e.text, id: (saved.map(\.id).max() ?? 0) + 1)
        saved.append(new)
        naming = new.id
    }

    func copyEase() {
        guard let m = moves.first, let e = shape(m) else { return }
        let b = AppModel.clipboard
        b.clearContents()
        b.setString(e.text, forType: .string)
        model.say(known(e).map { "Copied \($0.name)" } ?? "Copied this ease")
    }

    func pasteEase() {
        guard let e = model.copiedEase else { model.say("Copy an ease first: from another move, or a cubic-bezier(…) from anywhere."); return }
        model.setEase(e, moves, pasting: true)
    }

    /// F9 and its relatives: for the selected keyframes, or without any for both ends of the move under the playhead.
    func ease(into: Bool, out: Bool) {
        let name = into && out ? "Easy Ease" : (into ? "Easy Ease In" : "Easy Ease Out"), easy = Ease.easy
        if inPart {
            model.editKeys(name, parts) { p, i, dims, path in for way in [true, false] where way ? into : out { p.setEase(i, into: way, dims: dims, speed: 0, influence: easy.influence, path: path) } }
        } else if !model.keys.isEmpty { model.easyEase(into: into, out: out) } else {
            model.editMoves(moves, name) { p, m, _ in
                if out { p.easyEase(m.index, into: false, out: true) }
                if into { p.easyEase(m.index + 1, into: true, out: false) }
            }
        }
    }

    func side(_ s: Keyframe.Side) {
        let name = s == .hold ? "Hold Keyframes" : (s == .linear ? "Linear Keyframes" : "Smooth Keyframes")
        // (A hold is always for all dimensions.)
        if s != .hold, inPart { model.editKeys(name, parts) { p, i, dims, path in p.setSides(i, s, path: path, dims: Set(dims)) } } else if !model.keys.isEmpty { model.setSides(s) } else {
            model.editMoves(moves, name) { p, m, _ in
                p.setSide(m.index, out: s)
                if s != .hold { p.setSide(m.index + 1, into: s) }
            }
        }
    }

    /// Lets the selected keyframes stand still for a moment: speed 0 on both sides.
    func flatten() {
        model.editKeys("Flatten Speed", parts) { p, i, dims, path in for into in [true, false] { p.setEase(i, into: into, dims: dims, speed: 0, path: path) } }
    }
}

extension Clip {
    /// Every setting it has, in the inspector's order.
    var settings: [PropRef] {
        var out = specs.map { PropRef(id, $0.id) }
        for e in effects { out += (EffectRegistry.shared[e.type]?.allParams.map(\.id) ?? e.params.keys.sorted()).map { PropRef(id, $0, .effect(e.id)) } }
        for m in masks { out += ClipProps.mask.map { PropRef(id, $0.id, .mask(m.id)) } }
        for (t, o) in [(transitionIn, PropRef.Owner.transitionIn), (transitionOut, .transitionOut)] {
            if let t { out += (EffectRegistry.shared[t.type]?.allParams.map(\.id) ?? t.params.keys.sorted()).map { PropRef(id, $0, o) } }
        }
        return out
    }

    /// What a setting belongs to, when it isn't the clip itself: "Glow", "Mask 1".
    func owner(_ r: PropRef) -> String? {
        switch r.owner {
        case .clip: return nil
        case .effect(let e): return effect(e).flatMap { EffectRegistry.shared[$0.type]?.name } ?? "Effect"
        case .mask(let m): return mask(m)?.name ?? "Mask"
        case .transitionIn: return "Transition In"
        case .transitionOut: return "Transition Out"
        }
    }
}
