import AppKit
import EditCore

/// Something that is only drawn, as VoiceOver finds it (and anyone else who works the screen from outside): what it is, where it is, what
/// can be done with it. All of that is worked out when it is asked for, so it is never out of date.
@MainActor
final class HeardPart: NSAccessibilityElement {
    struct Words { var name = ""; var value: Any?; var selected = false; var enabled = true }
    private weak var view: NSView?
    private let area: () -> CGRect, words: () -> Words, press: (() -> Void)?, menu: (() -> NSMenu?)?, step: ((Int) -> Void)?
    /// What it consists of.
    var inside: [HeardPart] = [] { didSet { for p in inside { p.setAccessibilityParent(self) } } }

    /// `kind` says what it is where the system has no word for it; `step` goes one further or back. Everything gets the view it is drawn in:
    /// the system may keep a part for longer than that.
    init<V: NSView>(_ role: NSAccessibility.Role, _ kind: String? = nil, in view: V, at area: @escaping (V) -> CGRect, press: ((V) -> Void)? = nil, menu: ((V) -> NSMenu)? = nil,
                    step: ((V, Int) -> Void)? = nil, more: [(String, (V) -> Void)] = [], words: @escaping (V) -> Words) {
        self.view = view
        self.area = { [weak view] in view.map(area) ?? .zero }
        self.words = { [weak view] in view.map(words) ?? Words() }
        self.press = press.map { f in { [weak view] in if let view { f(view) } } }
        self.menu = menu.map { f in { [weak view] in view.map(f) } }
        self.step = step.map { f in { [weak view] n in if let view { f(view, n) } } }
        super.init()
        setAccessibilityRole(role)
        if let kind { setAccessibilityRoleDescription(kind) }
        setAccessibilityParent(view)
        if !more.isEmpty { setAccessibilityCustomActions(more.map { name, f in NSAccessibilityCustomAction(name: name) { [weak view] in if let view { f(view) }; return view != nil } }) }
    }

    override func accessibilityFrame() -> NSRect { view.map { NSAccessibility.screenRect(fromView: $0, rect: area()) } ?? .zero }
    override func accessibilityLabel() -> String? { words().name }
    override func accessibilityValue() -> Any? { words().value }
    override func isAccessibilitySelected() -> Bool { words().selected }
    override func isAccessibilityEnabled() -> Bool { words().enabled }
    override func accessibilityChildren() -> [Any]? { inside }
    override func accessibilityWindow() -> Any? { view?.window }
    override func accessibilityTopLevelUIElement() -> Any? { view?.window }

    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
    override func accessibilityPerformIncrement() -> Bool { step?(1); return step != nil }
    override func accessibilityPerformDecrement() -> Bool { step?(-1); return step != nil }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let view, let m = menu?() else { return false }
        let r = area().intersection(view.bounds)
        m.popUp(positioning: nil, at: r.isNull ? .zero : NSPoint(x: r.minX + min(12, r.width / 2), y: r.midY), in: view)
        return true
    }
    override func isAccessibilitySelectorAllowed(_ s: Selector) -> Bool {
        switch s {
        case #selector(accessibilityPerformPress): return press != nil
        case #selector(accessibilityPerformShowMenu): return menu != nil
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement): return step != nil
        default: return super.isAccessibilitySelectorAllowed(s)
        }
    }

    /// The innermost part at a point of the screen.
    fileprivate func part(at p: NSPoint) -> HeardPart? { accessibilityFrame().contains(p) ? inside.lazy.compactMap { $0.part(at: p) }.first ?? self : nil }
}

/// The parts a view has told about. The same thing is the same part the next time, so VoiceOver stays where it was.
@MainActor
final class HeardParts {
    private var kept: [String: HeardPart] = [:], used: Set<String> = []

    func part(_ key: String, _ made: () -> HeardPart) -> HeardPart {
        used.insert(key)
        if let p = kept[key] { return p }
        let p = made()
        kept[key] = p
        return p
    }

    func list(_ all: () -> [HeardPart]) -> [HeardPart] {
        used = []
        defer { kept = kept.filter { used.contains($0.key) } }
        return all()
    }

    static func hit(_ all: [Any]?, _ p: NSPoint) -> HeardPart? { (all as? [HeardPart])?.lazy.compactMap { $0.part(at: p) }.first }
}

extension LanesView {
    /// Lane by lane from the top: its clips with the transitions between them, then its keyframe rows.
    override func accessibilityChildren() -> [Any]? { spoken.list { scene.goal.bands.map { lane($0.lane) } } }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? { HeardParts.hit(accessibilityChildren(), p) ?? self }

    private func lane(_ l: Int) -> HeardPart {
        let p = spoken.part("lane \(l)") {
            HeardPart(.list, "lane", in: self, at: { v in
                let s = v.scene.layout
                return CGRect(x: 0, y: s.top(l) - CGFloat(v.pane.sight.top), width: v.bounds.width, height: s.height(l) + (s.band(l)?.open ?? 0))
            }) { v in
                let n = v.scene.lanes[l]?.count ?? 0, x = v.scene.comp.lane(l)
                let more = [(x.hidden, "hidden"), (x.muted, "muted"), (x.locked, "locked")].filter(\.0).map(\.1)
                return .init(name: v.pane.heads.title(l), value: ([n == 1 ? "1 clip" : "\(n) clips"] + more).joined(separator: ", "))
            }
        }
        var parts = (scene.lanes[l] ?? []).map { (t: $0.clip.start, part: clip($0.clip)) }
        parts += scene.transitions.filter { scene.blocks[$0.owner]?.clip.lane == l }.map { ($0.end, transition(TransitionRef($0.owner, atStart: $0.atStart))) }
        let rows = scene.goal.band(l)?.rows ?? []
        p.inside = parts.sorted { $0.t < $1.t }.map(\.part) + rows.indices.map { row(l, $0, rows[$0]) }
        return p
    }

    private func clip(_ k: Clip) -> HeardPart {
        let id = k.id, opens = k.kind == .comp ? "Open the Nested Clip" : (k.kind == .text ? "Edit the Words" : "Show or Hide Keyframes")
        return spoken.part("clip \(id)") {
            HeardPart(.layoutItem, k.kind == .comp ? "nested clip" : "\(Theme.word(k.kind).lowercased()) clip", in: self, at: { v in v.scene.blocks[id].map { v.rect($0) } ?? .zero },
                       press: { $0.pick(id, []) }, menu: { $0.pick(id, []); return TimelineMenus($0.pane).clip(id) },
                       more: [("Move the Playhead to It", { v in if let k = v.scene.blocks[id]?.clip { v.model.player.seek(k.start) } }), (opens, { _ = $0.open(.clip(id)) })]) { v in
                guard let b = v.scene.blocks[id] else { return .init() }
                let c = v.scene.comp, k = b.clip
                let words = ["\(c.clock(k.start)) to \(c.clock(k.end))"] + (v.scene.isLost(k) ? [Block.Badge.lost.help] : []) + b.badges.map(\.help) + (b.hasKeys ? ["Has keyframes"] : []) + (k.enabled ? [] : ["Switched off"])
                return .init(name: b.name, value: words.joined(separator: ". "), selected: v.pane.sight.selection.contains(id), enabled: !v.isLocked(k))
            }
        }
    }

    private func transition(_ r: TransitionRef) -> HeardPart {
        spoken.part("transition \(r.clip) \(r.atStart)") {
            HeardPart(.layoutItem, "transition", in: self, at: { v in v.window(r).flatMap { v.rect($0) } ?? .zero },
                       press: { $0.model.select(transition: r) }, menu: { $0.model.select(transition: r); return TimelineMenus($0.pane).transition(r) }) { v in
                guard let w = v.window(r) else { return .init() }
                let from = w.from.flatMap { v.scene.blocks[$0]?.name }.map { " from \($0)" } ?? "", to = w.to.flatMap { v.scene.blocks[$0]?.name }.map { " to \($0)" } ?? ""
                return .init(name: v.scene.name(w), value: "\(v.scene.comp.clock(w.end - w.start)) long" + from + to, selected: v.pane.sight.transition == r)
            }
        }
    }

    private func clip(of k: KeyRef) -> Clip? { scene.blocks[k.prop.clip]?.clip }

    /// The keyframes of a property. Of very many only those in view are told.
    private func row(_ l: Int, _ i: Int, _ r: LaneLayout.Row) -> HeardPart {
        func place(_ v: LanesView) -> CGRect {
            guard let b = v.scene.layout.band(l) else { return .zero }
            return CGRect(x: 0, y: b.rowsTop - CGFloat(v.pane.sight.top) + CGFloat(i) * LaneLayout.row, width: v.bounds.width, height: LaneLayout.row)
        }
        let clips = r.refs.compactMap { ref in scene.blocks[ref.clip].map { (ref: ref, clip: $0.clip) } }
        let keys = clips.flatMap { c in (c.clip.stored(c.ref)?.keys ?? []).map { (ref: c.ref, t: $0.t, at: c.clip.start + $0.t) } }
        let title = clips.first.map { $0.clip.title($0.ref) } ?? "", n = keys.count, s = pane.sight, view = s.time(0)...s.time(s.width)
        let p = spoken.part("row \(l) \(i) \(r.key) \(n)") { HeardPart(.list, "keyframes", in: self, at: place) { _ in .init(name: title, value: n == 1 ? "1 keyframe" : "\(n) keyframes") } }
        p.inside = (n > 300 ? Array(keys.filter { view.contains($0.at) }.prefix(300)) : keys).map { k in
            let key = KeyRef(k.ref, k.t)
            return spoken.part("key \(key)") {
                HeardPart(.layoutItem, "keyframe", in: self, at: { v in let r = place(v); return CGRect(x: CGFloat(v.pane.sight.x((v.clip(of: key)?.start ?? 0) + key.t)) - 6, y: r.minY, width: 12, height: r.height) },
                           press: { $0.pick(key, []) }, menu: { $0.pick(key, []); return TimelineMenus($0.pane).keys(key.prop) },
                           more: [("Move the Playhead to It", { v in if let c = v.clip(of: key) { v.model.player.seek(c.start + key.t) } })]) { v in
                    guard let c = v.clip(of: key), let q = c.stored(key.prop), let i = q.keyIndex(at: key.t) else { return .init() }
                    return .init(name: c.spec(key.prop)?.describe(q.keys[i].v) ?? "", value: "at \(v.scene.comp.clock(c.start + key.t))", selected: PickedKeys.has(v.picked.of(key.prop), key.t))
                }
            }
        }
        return p
    }
}

extension HeadsView {
    override func accessibilityChildren() -> [Any]? {
        spoken.list { groups().map { g in
            let p = spoken.part("group \(g)") { HeardPart(.group, in: self, at: { v in g.parts.map { v.place(of: $0) }.reduce(CGRect.null) { $0.union($1) } }) { _ in .init(name: g.name) } }
            p.inside = g.parts.map(told)
            return p
        } }
    }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? { HeardParts.hit(accessibilityChildren(), p) ?? self }

    /// One switch, name or value. What it does is what a click does.
    private func told(_ q: Part) -> HeardPart {
        spoken.part("\(q)") {
            let switches: Bool
            switch q {
            case .eye, .speaker, .lock, .diamond: switches = true
            default: switches = false
            }
            return HeardPart(switches ? .checkBox : .button, in: self, at: { $0.place(of: q) }, press: { $0.act(q) }, menu: { $0.menu(for: q) }) { $0.words(q) }
        }
    }
}

extension RulerView {
    override func accessibilityChildren() -> [Any]? {
        guard pane.scene.project != nil else { return [] }
        let comp = pane.scene.comp
        return spoken.list {
            [playhead()] + (comp.rangeIn == nil && comp.rangeOut == nil ? [] : [range()])
                // Of beats there are too many to tell one by one.
                + comp.markers.filter { $0.kind != .beat }.sorted { $0.t < $1.t }.map { marker($0.id) }
        }
    }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? { HeardParts.hit(accessibilityChildren(), p) ?? self }

    private func playhead() -> HeardPart {
        spoken.part("playhead") {
            HeardPart(.slider, in: self, at: { v in CGRect(x: CGFloat(v.pane.sight.x(v.pane.shownTime)) - 6, y: v.bounds.height - 14, width: 12, height: 14) },
                       menu: { TimelineMenus($0.pane).ruler($0.model.player.time) }, step: { $0.model.player.step($1) }) { v in .init(name: "Playhead", value: v.model.comp.clock(v.model.player.time)) }
        }
    }

    private func range() -> HeardPart {
        func ends(_ v: RulerView) -> (Double, Double) { let c = v.pane.scene.comp; return (c.rangeIn ?? 0, c.rangeOut ?? c.duration) }
        return spoken.part("range") {
            HeardPart(.button, "range", in: self, at: { v in let (a, b) = ends(v), s = v.pane.sight; return CGRect(x: s.x(a), y: 0, width: max(1, s.x(b) - s.x(a)), height: 12) },
                       press: { v in let (a, b) = ends(v); v.model.timeline.fit(a, b) }) { v in let (a, b) = ends(v), c = v.pane.scene.comp; return .init(name: "Marked Range", value: "\(c.clock(a)) to \(c.clock(b))") }
        }
    }

    private func marker(_ id: ID) -> HeardPart {
        func now(_ v: RulerView) -> Marker? { v.pane.scene.comp.markers.first { $0.id == id } }
        return spoken.part("marker \(id)") {
            HeardPart(.rulerMarker, "marker", in: self, at: { v in now(v).map { v.flag($0, CGFloat(v.pane.sight.x($0.t))) } ?? .zero },
                       press: { v in if let k = now(v) { v.model.select(marker: id); v.model.player.seek(k.t) } }, menu: { TimelineMenus($0.pane).marker(id) }, more: [("Edit", { $0.pane.showCard(id) })]) { v in
                guard let k = now(v) else { return .init() }
                return .init(name: k.name.isEmpty ? "Marker" : k.name, value: "at \(v.pane.scene.comp.clock(k.t))", selected: v.pane.sight.marker == id)
            }
        }
    }
}
