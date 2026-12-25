import AppKit
import EditCore
import EditEffects
import EditRender
import SwiftUI

/// The columns every line of the panel keeps to, so thirty rows read as one table.
struct Columns: Equatable {
    /// From the panel's right edge to the values.
    static let edge: CGFloat = 12
    /// Where labels start. Left of them are the diamond and its arrows.
    static let start: CGFloat = 28
    static let gap: CGFloat = 8
    static let value: CGFloat = 62
    static let row: CGFloat = 24
    /// From the panel's edges to the cards of effects and masks.
    static let card: CGFloat = 4

    let width: CGFloat
    var label: CGFloat { min(124, max(78, (width * 0.297).rounded())) }
    /// The control's column, between label and value.
    var control: CGFloat { max(40, width - Columns.start - label - Columns.gap - wideExtra) }
    private var wideExtra: CGFloat { Columns.gap + Columns.value + Columns.edge }
    /// Control and value together, for fields that need the room of both.
    var wide: CGFloat { control + Columns.gap + Columns.value }
    /// Everything right of the diamonds.
    var full: CGFloat { width - Columns.start - Columns.edge }
}

/// What the inspector keeps between its lines: what is folded and opened, what is being dragged, and the clip it shows.
@MainActor @Observable
final class Desk {
    @ObservationIgnored let model: AppModel
    @ObservationIgnored let ring = FieldRing()
    @ObservationIgnored let colors = ColorSource()
    @ObservationIgnored let window = WindowBox()
    @ObservationIgnored weak var box: NSView?
    /// What the lines of a clip scroll in.
    @ObservationIgnored weak var scroller: NSScrollView?

    init(_ m: AppModel) {
        model = m
        colors.model = m
        colors.side = { [weak self] in self?.frame ?? .zero }
        ring.order = { [weak self] in
            guard let self, let k = self.clip else { return [] }
            if let t = self.transition { return self.places(self.settings(t, k).map { .setting(t.owner, $0.id) }, k) }
            // On the magnetic lane the start can't be typed.
            let keys = m.keys.isEmpty || self.folds["keys"] == false ? [] : KeySummary(m).places
            return (k.lane == 0 && m.comp.magnetic ? [] : ["start"]) + ["length"] + keys + self.places(self.lines(k), k)
        }
        m.leaving = { [weak self] in self?.endTyping() }
        for s in Saved.list("inspectorFolds") { folds[String(s.dropFirst())] = s.hasPrefix("+") }
        var open: ID?
        meeting = Watcher({ [weak m] in open = m?.project?.id }, then: { [weak self] in self?.meet(open) })
    }

    /// The project that what is folded and opened belongs to. In another one the same ids are other things.
    @ObservationIgnored private var home: ID?
    @ObservationIgnored private var meeting: Watcher?
    private func meet(_ id: ID?) {
        guard id != home else { return }
        home = id
        folded = []; expressions = []; curves = [:]; unusual = []; explained = []; naming = nil
    }

    /// Where the panel is in the window, from its top left.
    var frame: CGRect {
        guard let b = box, let v = b.window?.contentView else { return .zero }
        let r = b.convert(b.bounds, to: v)
        return v.isFlipped ? r : CGRect(x: r.minX, y: v.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    // MARK: The clip that shows

    /// What is selected, and what it is in. Worked out once for each change, because every line asks for it.
    private struct Sight {
        let revision: Int, trail: ID?, lead: ID?, selection: Set<ID>, transition: TransitionRef?, marker: ID?
        let project: Project?, comp: Comp, clip: Clip?, others: [Clip]
    }
    @ObservationIgnored private var sight: Sight?

    private func look() -> Sight {
        // Hidden, the panel stays as it was: nothing in it is worked out, and it is where it was when it comes back.
        if let s = sight, !shows { return s }
        let r = model.revision, trail = model.trail.last, l = model.lead, all = model.selection, t = model.transition, mark = model.marker
        if let s = sight, s.revision == r, s.trail == trail, s.lead == l, s.selection == all, s.transition == t, s.marker == mark { return s }
        let comp = model.comp, clip = model.clip ?? comp.clip(t?.clip), others = all.count > 1 ? model.clips.filter { $0.id != clip?.id } : []
        let s = Sight(revision: r, trail: trail, lead: l, selection: all, transition: t, marker: mark, project: model.project, comp: comp, clip: clip, others: others)
        if let was = sight, was.clip?.id != clip?.id || was.transition != t || was.marker != mark { divide() }
        sight = s
        return s
    }
    /// False while the panel is hidden, or only the picture shows.
    var shows: Bool { model.panels.showInspector && !model.viewer.fullScreen }
    /// The transition whose settings show: no clip is selected then.
    var transition: TransitionRef? { model.selection.isEmpty ? model.transition : nil }
    var clip: Clip? { look().clip }
    /// The other selected clips: changes go to them too.
    var others: [Clip] { look().others }
    /// The composition they are in.
    var comp: Comp { look().comp }
    var project: Project? { look().project }
    /// Another one when the panel comes to be about something else.
    var subject: String {
        if let t = transition { return "\(t)" }
        if let k = clip { return "clip \(k.id)" }
        return "\(model.marker ?? "") \(comp.id)"
    }
    private func endTyping() {
        if let b = box, let t = b.window?.firstResponder as? NSTextView, t.isDescendant(of: b) { b.window?.makeFirstResponder(nil) }
    }

    /// The title the selected clips are the parts of, and what they were like when it was found.
    @ObservationIgnored var found: (parts: [String], title: TitleUse?) = ([], nil)
    /// The lines as they are in the list, whose they are, and how many rows were made so far.
    @ObservationIgnored var placed: (clip: ID?, lines: [PlacedLine], made: Int) = (nil, [], 0)
    @ObservationIgnored var sheet: (kind: ClipKind?, number: Int) = (nil, 0)

    // MARK: One after the other

    /// When the panel comes to be about something else, most of it is made anew, which takes longer than a frame may. So it comes in portions, from the
    /// top down: this is how many rows still have room in the present one.
    @ObservationIgnored private var room = Int.max
    /// Something asked for room since the last portion, and something had to wait.
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var refused = false
    @ObservationIgnored private var patience = 0
    @ObservationIgnored private var scheduled = false
    /// Goes up with every portion.
    private var portions = 0

    private func divide() {
        (room, asked, refused, patience) = (0, false, false, 5)
        goOn()
    }
    private func goOn() {
        guard !scheduled else { return }
        scheduled = true
        // (Later than the end of this turn: what came has to be drawn first, and clicks and drags get their turn.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.006) { [weak self] in
            guard let self else { return }
            scheduled = false
            guard room != .max else { return }
            if refused {
                (room, asked, refused, patience) = (5, false, false, 5)
                portions += 1
            } else if asked || patience == 0 { room = .max; return }
            patience -= 1
            goOn()
        }
    }
    /// Whether something new that costs as much as some rows may come right now. Who can't asks again with the next portion.
    func comes(_ rows: Int = 1) -> Bool {
        guard room != .max, rows > 0 else { return true }
        asked = true
        if room > 0 { room -= rows; return true }
        _ = portions
        refused = true
        return false
    }
    /// Somebody clicks into the panel: all of it has to be there by then, so that the click meets what it is meant for.
    func hurry() {
        guard room != .max else { return }
        room = .max
        portions += 1
        box?.layoutSubtreeIfNeeded()
    }

    // MARK: Folding

    /// How parts open and the list moves. Not at all for people who asked the system for less movement.
    static var glide: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.15) }

    /// Sections somebody opened (true) or folded (false). The rest open by themselves when they are used.
    private(set) var folds: [String: Bool] = [:]
    func fold(_ name: String, _ open: Bool) {
        folds[name] = open
        Saved.set("inspectorFolds", folds.map { ($0.value ? "+" : "-") + $0.key }.sorted())
    }
    /// Effects whose settings are folded away.
    var folded: Set<ID> = []
    /// Expressions that show under their settings.
    var expressions: Set<PropRef> = []
    /// Tone curves somebody opened (true) or folded (false).
    var curves: [PropRef: Bool] = [:]
    /// Goes up when a preset of one's own is saved or deleted.
    var presets = 0
    /// Goes up when a small picture that was asked for is ready.
    var pictures = 0
    /// Widths and heights that are changed separately, or together when that isn't usual for them.
    var unusual: Set<PropRef> = []
    /// Effects that tell what they do.
    var explained: Set<ID> = []
    /// The effect whose name is being typed.
    var naming: ID?
    /// The clip whose picture is being made for ChimeraFX Studio.
    var grading: ID?
    /// Draws clips by themselves, away from the main thread.
    @ObservationIgnored var painter: RenderEngine?
    @ObservationIgnored let drawing = DispatchQueue(label: "chimeraedit.inspector", qos: .userInitiated)
    /// What looks are called, once it was read.
    @ObservationIgnored var names: [String: String] = [:]

    // MARK: Moving effects

    /// Where something that is being dragged over the panel would go.
    enum Landing: Equatable {
        /// On the clip as a whole.
        case clip
        /// Before the effect with this number.
        case effect(Int)
    }
    var landing: Landing?
    /// The effect that is being moved, and how far down its head is held.
    var lifted: ID?
    /// Where the heads of the effects and the ends of their cards are, in the panel.
    @ObservationIgnored var heads: [ID: CGRect] = [:]
    /// True while the panel itself chooses an effect or a mask: it is in sight already.
    @ObservationIgnored private(set) var quiet = false

    /// Makes an effect the one that is worked on: the viewer shows its points.
    func pick(effect e: ID?) { quietly { if model.effect != e { model.effect = e } } }
    func pick(mask m: ID?) { quietly { if model.mask != m { model.mask = m } } }
    /// A line was clicked: the viewer shows the handles for what is worked on. Placing the clip takes them back from effects and masks.
    func touched(_ l: PanelLine) {
        switch l {
        case .setting(.effect(let e), _), .heading(.effect(let e), _), .effect(let e), .effectNote(let e): pick(effect: e)
        case .title(let p) where p.places: pick(effect: nil); pick(mask: nil)
        case .setting(.clip, let id):
            guard let kind = clip?.kind, Part.allCases.contains(where: { $0.places && $0.settings(kind).contains { $0.id == id } }) else { return }
            pick(effect: nil); pick(mask: nil)
        default: break
        }
    }
    func quietly(_ f: () -> Void) {
        quiet = true
        f()
        // The panel hears of the change in the next turn.
        DispatchQueue.main.async { DispatchQueue.main.async { self.quiet = false } }
    }

    // MARK: Changing

    /// The drag that is going on, the press of the mouse it began with, and how many were given up by then.
    @ObservationIgnored private var running: (name: String, press: Int, givenUp: Int)?
    private var press: Int {
        if let e = NSApp.currentEvent, [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(e.type) { return e.eventNumber }
        return NSEvent.pressedMouseButtons & 1 == 1 ? running?.press ?? -1 : -1
    }

    /// Runs one small change of a drag. All of them are one undo step; after Escape the rest of the drag does nothing.
    func move(_ name: String, _ done: Bool, _ change: (String) -> Void) {
        let p = press
        if let r = running, r.name == name, r.press == p, r.givenUp != model.givenUp {
            if done { running = nil }
            return
        }
        change(name)
        running = done ? nil : (name, p, model.givenUp)
        if done { model.endGesture() }
    }
    /// Everything as it was before typing or a drag began.
    func giveUp() { model.cancelGesture(); running = nil }

    /// `part`: only the first or the second number of a point is meant.
    func set(_ r: PropRef, _ v: Value, part: Int? = nil, _ done: Bool = true) {
        if case .effect(let e) = r.owner { pick(effect: e) }
        move("\(r)", done) { model.set(r, v, part: part, gesture: $0) }
    }
}

/// Something that comes a little later when much has to be made at once. Until then its place stays empty.
struct Later<Content: View>: View {
    let desk: Desk
    let height: CGFloat
    /// What it costs, in rows.
    let rows: Int
    var locked = false
    @ViewBuilder let content: () -> Content
    @State private var here = Here()

    /// Whether it is there and locked. Once there, it stays; that it is locked shows when there is room for it, because every control in it changes.
    @MainActor private final class Here {
        private var locked: Bool?
        func now(_ d: Desk, _ rows: Int, _ l: Bool) -> Bool? {
            if locked != l, d.comes(locked == nil ? rows : 1) { locked = l }
            return locked
        }
    }

    var body: some View { if let l = here.now(desk, rows, locked) { content().disabled(l) } else { Color.clear.frame(height: height) } }
}

/// The parts of the panel, each with a title that folds it.
enum Part: String, CaseIterable {
    case texts, text, style, animator, shape, trim, solid, effects, transform, depth, crop, masks, blending, time, audio, blur

    var title: String {
        switch self {
        case .style: return "Text Style"
        case .animator: return "Text Animator"
        case .trim: return "Trim and Dash"
        case .solid: return "Color"
        case .depth: return "3D"
        case .blur: return "Motion Blur"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
    /// Folded until something in it is used: most clips never need it.
    var rare: Bool { [.style, .animator, .trim, .depth, .crop, .masks, .time, .blur].contains(self) }

    /// Says where the clip is and which part of it shows.
    var places: Bool { self == .transform || self == .depth || self == .crop }

    /// What the panel shows for a clip, in order. Together with clips of other kinds, what they have in common comes first: where they are.
    static func of(_ k: ClipKind, mixed: Bool) -> [Part] {
        let all = of(k)
        return mixed && all.contains(.transform) ? [.transform] + all.filter { $0 != .transform } : all
    }

    /// What a kind of clip shows: what it is made of, then where it is. Both are in sight together, and stay in their place however many
    /// effects come after them.
    static func of(_ k: ClipKind) -> [Part] {
        switch k {
        case .video, .comp: return [.transform, .depth, .effects, .crop, .masks, .blending, .time, .audio, .blur]
        case .image: return [.transform, .depth, .effects, .crop, .masks, .blending, .blur]
        case .audio: return [.audio, .effects, .time]
        case .text: return [.text, .transform, .style, .animator, .depth, .effects, .masks, .blending, .blur]
        case .shape: return [.shape, .transform, .trim, .depth, .effects, .masks, .blending, .blur]
        // (A generator is a color with an effect that draws.)
        case .solid: return [.solid, .effects, .transform, .depth, .crop, .masks, .blending, .blur]
        case .adjustment: return [.effects, .masks, .blending]
        case .null: return [.transform, .depth]
        }
    }

    /// The clip's settings in it, in order.
    func settings(_ k: ClipKind) -> [ParamSpec] {
        switch self {
        case .text: return Part.words
        case .style: return ClipProps.text.filter { s in s.group != "Text Animator" && !Part.words.contains { $0.id == s.id } }
        case .animator: return ClipProps.text.filter { $0.group == "Text Animator" }
        case .shape: return ClipProps.shape.filter { $0.group == "Shape" }
        case .trim: return ClipProps.shape.filter { $0.group == "Trim Outline" }
        case .solid: return ClipProps.solid
        case .transform: return [ClipProps.position, ClipProps.scale, ClipProps.rotation] + (k == .null ? [] : [ClipProps.opacity]) + [ClipProps.anchor]
        case .depth: return [ClipProps.rotationX, ClipProps.rotationY, ClipProps.depth] + (k == .null ? [] : [ClipProps.skew])
        case .crop: return ClipProps.crop
        case .blending: return k == .adjustment ? [ClipProps.opacity] : []
        case .audio: return ClipProps.audio
        case .texts, .effects, .masks, .time, .blur: return []
        }
    }
    /// What every text needs. The rest is for how it is dressed up.
    private static let words = ["text", "font", "weight", "size", "color", "align", "tracking", "leading"].compactMap { id in ClipProps.text.first { $0.id == id } }
}

/// What a setting's row shows. Rows are only drawn again when this changes.
struct Reading: Equatable {
    enum Mark { case fixed, still, here, elsewhere }
    var ref: PropRef
    var value: Value
    /// Its keyframes: can't have any, has none, has one at the playhead, has some at other times.
    var mark = Mark.still
    /// Keyframes left and right of the playhead.
    var before = false, after = false
    var changed = false
    /// Other selected clips have another value.
    var mixed = false
    var code: String?
    var problem: String?
    /// The expression shows below.
    var open = false
    /// The curve shows below.
    var large = false

    var lit: Bool { mark == .here || mark == .elsewhere || code != nil }
}

extension Desk {
    func isLocked(_ k: Clip) -> Bool { comp.isLocked(k) }
    func spec(_ id: String, _ owner: PropRef.Owner) -> ParamSpec? { clip.flatMap { model.spec(PropRef($0.id, id, owner), of: $0) } }

    /// Shows a value in the viewer without setting it, on all clips it would be set on; nil takes it away.
    func tryOut(_ r: PropRef, _ v: Value?) {
        guard let v else { model.player.tryOut(nil); return }
        let all = model.targets(r)
        model.player.tryOut { c in for o in all { if let i = c.index(o.clip) { c.clips[i].store(o, Prop(v)) } } }
    }
    /// The same for what isn't a setting: a blend mode, for example. `alone`: only the clip that shows in the panel is meant.
    func tryOut(alone: Bool = false, _ f: ((inout Clip) -> Void)?) {
        guard let f, let id = clip?.id else { model.player.tryOut(nil); return }
        let all = alone ? [id] : Set(model.editable.map(\.id)).union([id])
        model.player.tryOut { c in for i in c.clips.indices where all.contains(c.clips[i].id) { f(&c.clips[i]) } }
    }

    /// Reads a setting at the playhead.
    func read(_ owner: PropRef.Owner, _ s: ParamSpec) -> Reading? {
        let now = look(), clip = now.clip, others = now.others
        guard let k = clip else { return nil }
        let ref = PropRef(k.id, s.id, owner)
        var r = Reading(ref: ref, value: s.def, mark: s.animatable ? .still : .fixed)
        r.open = expressions.contains(ref)
        if let p = k.stored(ref) {
            r.changed = true
            if p.isAnimated {
                let t = shows ? model.localTime(k) : 0
                r.value = model.evaluator.value(p, s, clip: k, at: t, key: k.key(ref))
                r.code = p.expression
                r.problem = p.expression == nil ? nil : model.evaluator.errors[k.key(ref)]
                if !p.keys.isEmpty {
                    let n = p.near(t, model.tolerance)
                    r.mark = n.here ? .here : .elsewhere
                    r.before = n.before; r.after = n.after
                }
            } else { r.value = p.value }
        }
        if s.kind == .curve { r.large = isLarge(ref, k, bent: r.changed) }
        if !others.isEmpty { r.mixed = differs(ref, k.stored(ref), k, others) }
        return r
    }

    /// True when another selected clip has something else stored for a setting.
    private func differs(_ r: PropRef, _ mine: Prop?, _ k: Clip, _ others: [Clip]) -> Bool {
        let type: String? = { if case .effect(let e) = r.owner { return k.effect(e)?.type }; return nil }()
        for o in others {
            if case .effect = r.owner {
                if let twin = o.effects.first(where: { $0.type == type }), twin.params[r.id] != mine { return true }
            } else if r.owner == .clip, o.spec(r.id) != nil, o.props[r.id] != mine { return true }
        }
        return false
    }

    /// True while a setting's condition holds: the choice, switch or slider it belongs to has a right value. (A moving slider counts all the
    /// time, or rows would come and go during playback.)
    func holds(_ c: ParamSpec.Condition?, _ owner: PropRef.Owner, _ k: Clip) -> Bool {
        guard let c else { return true }
        let r = PropRef(k.id, c.param, owner)
        guard let s = k.spec(r) else { return true }
        var v = s.def
        if let p = k.stored(r) { v = p.isAnimated ? model.evaluator.value(p, s, clip: k, at: model.localTime(k), key: k.key(r)) : p.value }
        if c.over != nil, k.stored(r)?.isAnimated == true { return true }
        return c.holds(v)
    }
}

extension Prop {
    /// Whether a keyframe is at a time, and whether there are any before and after it.
    func near(_ t: Double, _ tolerance: Double) -> (here: Bool, before: Bool, after: Bool) {
        var lo = 0, hi = keys.count
        while lo < hi { let m = (lo + hi) / 2; if keys[m].t < t - tolerance { lo = m + 1 } else { hi = m } }
        let here = lo < keys.count && keys[lo].t <= t + tolerance
        return (here, lo > 0, (here ? lo + 1 : lo) < keys.count)
    }
}
