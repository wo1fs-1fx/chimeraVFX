import AppKit
import EditCore

/// The column at the left of the lanes: their names and switches, and for keyframe rows the property, its value at the playhead
/// and the way to the next keyframe.
@MainActor
final class HeadsView: NSView {
    private let model: AppModel
    private unowned let pane: TimelinePane

    enum Part: Equatable {
        case lane(Int), eye(Int), speaker(Int), lock(Int)
        /// Of a row: the lane and which one. A value has one number or two.
        case name(Int, Int), value(Int, Int, Int), previous(Int, Int), diamond(Int, Int), next(Int, Int)
        var row: (lane: Int, index: Int)? {
            switch self {
            case .name(let l, let i), .value(let l, let i, _), .previous(let l, let i), .diamond(let l, let i), .next(let l, let i): return (l, i)
            default: return nil
            }
        }
        var lane: Int {
            switch self {
            case .lane(let l), .eye(let l), .speaker(let l), .lock(let l): return l
            default: return row?.lane ?? 0
            }
        }
    }
    let spoken = HeardParts()
    private var over: Part? { didSet { if over != oldValue { needsDisplay = true; tip() } } }
    private var down: (part: Part, at: CGPoint, value: Value, ref: PropRef?, moved: Bool)?

    init(_ model: AppModel, _ pane: TimelinePane) {
        self.model = model
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clipsToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Lanes")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private var scene: LaneScene { pane.scene }
    private var top: CGFloat { CGFloat(pane.sight.top) }

    // MARK: What a lane is called

    /// A lane's own name, or what is on it. "Titles 2" is the second one with titles.
    func title(_ l: Int) -> String {
        if let n = scene.comp.lane(l).name, !n.isEmpty { return n }
        func plain(_ l: Int) -> String {
            if l == 0 { return "Main" }
            let kinds = Set((scene.lanes[l] ?? []).map(\.clip.kind))
            if kinds.isEmpty { return l > 0 ? "Lane \(l)" : "Lower \(-l)" }
            if kinds == [.text] { return "Titles" }
            if kinds == [.audio] { return "Sound" }
            if kinds == [.adjustment] { return "Adjustments" }
            if kinds == [.shape] { return "Shapes" }
            if kinds == [.null] { return "Nulls" }
            if kinds == [.comp] { return "Nested Clips" }
            if kinds.isSubset(of: [.video, .image]) { return "Pictures" }
            if kinds.isSubset(of: [.text, .shape, .solid]) { return "Graphics" }
            return l > 0 ? "Lane \(l)" : "Lower \(-l)"
        }
        let name = plain(l)
        guard l != 0, !name.contains(where: \.isNumber) else { return name }
        // Counted from the main lane outwards.
        let before = (l > 0 ? Array(1..<max(1, l)) : Array((l + 1)..<0)).filter { scene.comp.lane($0).name == nil && plain($0) == name }.count
        return before == 0 ? name : "\(name) \(before + 1)"
    }

    private func has(_ l: Int) -> (picture: Bool, sound: Bool) {
        let list = scene.lanes[l] ?? []
        return (list.isEmpty ? l >= 0 : list.contains { $0.clip.kind.isVisual }, list.contains { $0.hasSound })
    }

    // MARK: Rows

    /// The clip a row speaks for: the lead one, else the one under the playhead, else the first.
    func ref(_ lane: Int, _ i: Int) -> PropRef? {
        guard let b = scene.layout.band(lane), b.rows.indices.contains(i) else { return nil }
        return ref(b.rows[i])
    }
    private func ref(_ r: LaneLayout.Row) -> PropRef? {
        let t = model.player.calm
        return r.refs.first { $0.clip == pane.sight.lead } ?? r.refs.first { scene.blocks[$0.clip]?.clip.contains(t) ?? false } ?? r.refs.first
    }

    /// What a row says: worked out once for each change, for drawing and for the pointer.
    private struct Reading {
        let ref: PropRef, title: String, owner: String?, texts: Texts
        /// It has keyframes: at all, at the playhead, before it, after it.
        let keyed: Bool, here: Bool, before: Bool, after: Bool
    }
    private var readings: [Int: [String: Reading]] = [:]
    /// (VoiceOver goes on asking about rows that are gone by now.)
    private func reading(_ b: LaneLayout.Band, _ i: Int) -> Reading? { b.rows.indices.contains(i) ? readings[b.lane]?[b.rows[i].key] : nil }

    /// Reads the rows again: after a change, and when the playhead shows another moment. As they are going to be, and those that are still closing.
    func refresh() {
        let bands = (scene.goal.bands + scene.layout.bands).filter { !$0.rows.isEmpty }
        guard !bands.isEmpty || !readings.isEmpty else { return }
        readings = [:]
        for b in bands { for r in b.rows where readings[b.lane]?[r.key] == nil { readings[b.lane, default: [:]][r.key] = read(r) } }
        needsDisplay = true
    }

    private func read(_ r: LaneLayout.Row) -> Reading? {
        guard let ref = ref(r), let k = scene.blocks[ref.clip]?.clip, let s = model.spec(ref, of: k) else { return nil }
        let keys = k.stored(ref)?.keys ?? [], t = model.localTime(k), e = model.tolerance
        return Reading(ref: ref, title: s.name, owner: k.owner(ref), texts: texts(model.value(ref), s), keyed: !keys.isEmpty, here: model.key(ref) != nil,
                       before: keys.first.map { $0.t < t - e } ?? false, after: keys.last.map { $0.t > t + e } ?? false)
    }

    private struct Texts { var parts: [String] = []; var swatch: NSColor?; var isWord = false }
    private func texts(_ v: Value, _ s: ParamSpec) -> Texts {
        func n(_ d: Double) -> String { Calc.text(d, digits: abs(d) >= 100 ? 0 : (s.unit == .percent || s.unit == .degrees || s.unit == .px ? 1 : max(2, s.digits))) }
        switch v {
        case .number(let d):
            if s.kind == .toggle { return Texts(parts: [d != 0 ? "On" : "Off"]) }
            return Texts(parts: [n(d) + (s.unit == .percent || s.unit == .degrees ? s.unit.rawValue : "")])
        // A scale that is the same both ways is one number.
        case .point(let p) where s.isLinked && abs(p.x - p.y) < 1e-6: return Texts(parts: [n(p.x) + (s.unit == .percent ? "%" : "")])
        // Two of them have little room: whole pixels will do.
        case .point(let p): return Texts(parts: [p.x, p.y].map { s.unit == .px ? Calc.text($0, digits: 0) : n($0) })
        case .color(let c): return Texts(swatch: c.ns)
        default: return Texts(parts: [String(s.describe(v).prefix(24))], isWord: true)
        }
    }

    /// Long numbers are a little smaller, so that the name of the setting stays whole.
    private static let valueFonts = [9.5, 8.75, 8].map { Theme.digits($0, .medium) }, rowFont = Theme.font(10.5, 500)
    private static let valueEnd = CGFloat(TimelineState.header) - 44, arrowMid = CGFloat(TimelineState.header) - 23

    private func rowRect(_ b: LaneLayout.Band, _ i: Int) -> CGRect { CGRect(x: 0, y: b.rowsTop - top + CGFloat(i) * LaneLayout.row, width: bounds.width, height: LaneLayout.row) }
    /// Where the parts of a value are, right to left before the arrows.
    private func valueRects(_ q: Reading, _ r: CGRect) -> (font: NSFont, list: [CGRect]) {
        var x = HeadsView.valueEnd, out: [CGRect] = []
        let room = x - 12 - 6 - Ink.line(q.title, HeadsView.rowFont, Theme.text).width, fonts = HeadsView.valueFonts
        func width(_ s: String, _ f: NSFont) -> CGFloat { Ink.line(s, f, Theme.text).width }
        let font = q.texts.isWord ? fonts[0] : fonts.first { f in q.texts.parts.reduce(-5) { $0 + width($1, f) + 5 } <= room } ?? fonts[fonts.count - 1]
        for s in q.texts.parts.reversed() {
            let w = min(q.texts.isWord ? max(24, room) : 74, width(s, font))
            out.insert(CGRect(x: x - w, y: r.minY, width: w, height: r.height), at: 0)
            x -= w + 5
        }
        return (font, out)
    }

    // MARK: Drawing

    private static let laneFont = Theme.font(11, 560)

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let dirty = dirtyRect.intersection(bounds)
        Meter.measure("heads") { draw(c, dirty) }
    }

    private func draw(_ c: CGContext, _ dirty: CGRect) {
        c.setFillColor(Theme.window.cgColor)
        c.fill(dirty)
        for b in scene.layout.bands where b.bottom - top > dirty.minY - 4 && b.y - top < dirty.maxY + 4 {
            if b.lane == 0 {
                c.setFillColor(Theme.hex(0x23212C).cgColor)
                c.fill(CGRect(x: 0, y: b.y - top - 4, width: bounds.width, height: b.height + 8))
            }
            lane(b, c)
            if b.open > 0.5 { rows(b, c) }
        }
        c.setFillColor(Theme.void.cgColor)
        c.fill(CGRect(x: bounds.width - 1, y: dirty.minY, width: 1, height: dirty.height))
    }

    private func buttons(_ b: LaneLayout.Band) -> [(Part, CGRect)] {
        let l = b.lane, h = has(l), mid = b.y - top + b.height / 2
        var x = bounds.width - 27, out: [(Part, CGRect)] = []
        for p in [.lock(l)] + (h.sound ? [Part.speaker(l)] : []) + (h.picture ? [Part.eye(l)] : []) {
            out.append((p, CGRect(x: x, y: mid - 10, width: 20, height: 20)))
            x -= 21
        }
        return out
    }

    private func lane(_ b: LaneLayout.Band, _ c: CGContext) {
        let l = b.lane, lane = scene.comp.lane(l), near = over.map { $0.lane == l && $0.row == nil } ?? false, mid = b.y - top + b.height / 2
        var right = bounds.width - 10
        for (p, r) in buttons(b) {
            let on: Bool, name: String, color: NSColor
            switch p {
            case .eye: on = lane.hidden; name = on ? "eye.slash.fill" : "eye"; color = Theme.text2
            case .speaker: on = lane.muted; name = on ? "speaker.slash.fill" : "speaker.wave.2.fill"; color = Theme.text2
            default: on = lane.locked; name = on ? "lock.fill" : "lock.open"; color = Theme.text2
            }
            guard on || near else { continue }
            if over == p {
                c.setFillColor(Theme.hover.withAlphaComponent(0.8).cgColor)
                c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
                c.fillPath()
            }
            Ink.draw(Ink.symbol(name, 10, on ? Theme.accent : (over == p ? Theme.text : color), .medium), around: CGPoint(x: r.midX, y: r.midY), in: c)
            right = min(right, r.minX - 4)
        }
        let quiet = lane.hidden || (scene.lanes[l] ?? []).isEmpty && l != 0
        let ink = quiet ? Theme.text3 : (l == 0 ? Theme.text : Theme.text2)
        Ink.draw(Ink.line(title(l), HeadsView.laneFont, ink), at: CGPoint(x: 12, y: Ink.snap(mid + 3.9)), width: right - 12, ground: l == 0 ? Theme.hex(0x23212C) : Theme.window, in: c)
    }

    private func rows(_ b: LaneLayout.Band, _ c: CGContext) {
        let area = CGRect(x: 0, y: b.y + b.height - top + 1, width: bounds.width, height: b.open)
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: area)
        c.setFillColor(Theme.hex(0x18171E).cgColor)
        c.fill(area)
        for i in b.rows.indices {
            let r = rowRect(b, i)
            guard r.maxY > 0, r.minY < bounds.height, let q = reading(b, i) else { continue }
            let near = over?.row.map { $0.lane == b.lane && $0.index == i } ?? false, chosen = picked.contains(q.ref)
            if chosen {
                c.setFillColor(Theme.accentDeep.withAlphaComponent(near ? 0.5 : 0.38).cgColor)
                c.fill(r)
            } else if near {
                c.setFillColor(Theme.hover.withAlphaComponent(0.35).cgColor)
                c.fill(r)
            } else if i > 0 {
                c.setFillColor(Theme.void.withAlphaComponent(0.35).cgColor)
                c.fill(CGRect(x: 0, y: r.minY - 0.5, width: r.width, height: 1 / Ink.scale))
            }
            let base = Ink.snap(r.midY + 3.5), t = q.texts
            var left = HeadsView.valueEnd
            if let w = t.swatch {
                let box = CGRect(x: left - 20, y: r.midY - 5, width: 20, height: 10)
                c.addPath(CGPath(roundedRect: box, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
                c.setFillColor(w.cgColor)
                c.fillPath()
                left = box.minX
            }
            let values = valueRects(q, r)
            for (n, box) in values.list.enumerated() {
                let hot = over == .value(b.lane, i, n)
                Ink.draw(Ink.line(t.parts[n], values.font, hot ? Theme.text : (q.keyed ? Theme.accentBright : Theme.text2)), at: CGPoint(x: box.minX, y: base), width: box.width, ground: Theme.hex(0x18171E), in: c)
                if hot { c.setFillColor(Theme.accent.cgColor); c.fill(CGRect(x: box.minX, y: base + 2, width: box.width, height: 1)) }
                left = min(left, box.minX)
            }
            let curved = pane.sight.curves.contains(q.ref), color = over == .name(b.lane, i) ? Theme.text : (curved ? Theme.accentBright : Theme.text2)
            let name = Ink.line(q.title, HeadsView.rowFont, color), room = left - 12 - 3, ground = near ? Theme.hex(0x222029) : Theme.hex(0x18171E)
            Ink.draw(name, at: CGPoint(x: 12, y: base), width: room, ground: ground, in: c)
            // Whose setting it is, as far as there is room: the setting itself counts more.
            if let o = q.owner, room - name.width > 18 { Ink.draw(Ink.line(o, HeadsView.rowFont, Theme.text3), at: CGPoint(x: 12 + name.width + 5, y: base), width: room - name.width - 5, ground: ground, in: c) }
            if curved { c.setFillColor(Theme.accent.cgColor); c.fillEllipse(in: CGRect(x: 4, y: r.midY - 2, width: 4, height: 4)) }
            arrows(b.lane, i, q, r, near, c)
        }
    }

    private func arrows(_ l: Int, _ i: Int, _ q: Reading, _ r: CGRect, _ near: Bool, _ c: CGContext) {
        let m = CGPoint(x: HeadsView.arrowMid, y: r.midY), hot = over == .diamond(l, i)
        let d = CGMutablePath(), s: CGFloat = 4.2
        d.move(to: CGPoint(x: m.x, y: m.y - s)); d.addLine(to: CGPoint(x: m.x + s, y: m.y)); d.addLine(to: CGPoint(x: m.x, y: m.y + s)); d.addLine(to: CGPoint(x: m.x - s, y: m.y)); d.closeSubpath()
        c.addPath(d)
        if q.here { c.setFillColor((hot ? Theme.accentBright : Theme.accent).cgColor); c.fillPath() } else {
            c.setStrokeColor((hot ? Theme.accentBright : (q.keyed ? Theme.text2 : Theme.text3)).cgColor)
            c.setLineWidth(1.2)
            c.strokePath()
        }
        guard near, q.keyed else { return }
        for (p, name, x, can) in [(Part.previous(l, i), "chevron.left", m.x - 13, q.before), (.next(l, i), "chevron.right", m.x + 13, q.after)] {
            Ink.draw(Ink.symbol(name, 8, over == p && can ? Theme.accentBright : Theme.text2, .bold), around: CGPoint(x: x, y: m.y), alpha: can ? 1 : 0.35, in: c)
        }
    }

    // MARK: The pointer

    private func part(at p: CGPoint) -> Part? {
        let y = p.y + top
        if let (b, i) = scene.layout.row(at: y) {
            let m = HeadsView.arrowMid
            if p.x > m + 6.5 { return .next(b.lane, i) }
            if p.x > m - 6.5 { return .diamond(b.lane, i) }
            if p.x > m - 20 { return .previous(b.lane, i) }
            if let q = reading(b, i) {
                let rects = valueRects(q, rowRect(b, i)).list
                // (A short number is as easy to hit as a long one.)
                if let n = rects.indices.first(where: { p.x <= rects[$0].maxX + 4 && p.x >= rects[$0].minX - 4 - ($0 == 0 ? max(0, 20 - rects[$0].width) : 0) }) { return .value(b.lane, i, n) }
                if q.texts.swatch != nil, p.x > HeadsView.valueEnd - 22 { return .value(b.lane, i, 0) }
            }
            return .name(b.lane, i)
        }
        guard let b = scene.layout.bands.first(where: { y >= $0.y - 1.5 && y < $0.y + $0.height + 1.5 }) else { return nil }
        return buttons(b).first { $0.1.contains(p) }?.0 ?? .lane(b.lane)
    }

    private func tip() { toolTip = over.flatMap(help) }
    private func isLocked(_ lane: Int, _ row: Int) -> Bool { ref(lane, row).flatMap { scene.blocks[$0.clip]?.clip }.map(model.isLocked) ?? false }
    func help(_ q: Part) -> String? {
        switch q {
        case .lane(let l): return "\(title(l)): click to select its clips, double-click to rename"
        case .eye(let l): return scene.comp.lane(l).hidden ? "Show this lane" : "Hide this lane"
        case .speaker(let l): return scene.comp.lane(l).muted ? "Unmute this lane" : "Mute this lane"
        case .lock(let l): return scene.comp.lane(l).locked ? "Unlock this lane" : "Lock this lane"
        case .name(let l, let i): return ref(l, i).flatMap { r in scene.blocks[r.clip].map { "\($0.clip.title(r)) of \($0.name). \(isLocked(l, i) ? "It is locked: double-click to see its curve" : "Click to select its keyframes, double-click to see its curve")" } }
        case .value(let l, let i, _): return isLocked(l, i) ? "It is locked" : "Drag to change it, click to type"
        case .previous: return "Previous keyframe"
        case .diamond(let l, let i): return isLocked(l, i) ? "It is locked" : ref(l, i).map { (model.key($0) == nil ? "Add a keyframe at the playhead" : "Remove this keyframe") + ". ⌥-click for an expression" }
        case .next: return "Next keyframe"
        }
    }

    // MARK: Told to VoiceOver

    /// Lane by lane: its name and switches, and a group for each keyframe row.
    func groups() -> [(name: String, parts: [Part])] {
        scene.goal.bands.flatMap { b -> [(name: String, parts: [Part])] in
            let title = title(b.lane)
            return [(title, [.lane(b.lane)] + buttons(b).map(\.0).reversed())] + b.rows.indices.compactMap { i in
                guard let q = reading(b, i) else { return nil }
                let values = q.texts.parts.isEmpty ? 1 : q.texts.parts.count
                return ("\([q.owner, q.title].compactMap { $0 }.joined(separator: " · ")), \(title)", [.name(b.lane, i)] + (0..<values).map { .value(b.lane, i, $0) } + [.previous(b.lane, i), .diamond(b.lane, i), .next(b.lane, i)])
            }
        }
    }

    func place(of q: Part) -> CGRect {
        guard let b = scene.layout.band(q.lane) else { return .zero }
        guard let i = q.row?.index else { return buttons(b).first { $0.0 == q }?.1 ?? CGRect(x: 0, y: b.y - top, width: bounds.width - 70, height: b.height) }
        let r = rowRect(b, i), m = HeadsView.arrowMid
        switch q {
        case .value(_, _, let n):
            let all = reading(b, i).map { valueRects($0, r).list } ?? []
            return all.indices.contains(n) ? all[n] : CGRect(x: HeadsView.valueEnd - 22, y: r.minY, width: 22, height: r.height)
        case .previous: return CGRect(x: m - 20, y: r.minY, width: 13, height: r.height)
        case .diamond: return CGRect(x: m - 6.5, y: r.minY, width: 13, height: r.height)
        case .next: return CGRect(x: m + 6.5, y: r.minY, width: 13, height: r.height)
        default: return CGRect(x: 0, y: r.minY, width: 60, height: r.height)
        }
    }

    func words(_ q: Part) -> HeardPart.Words {
        let lane = scene.comp.lane(q.lane), row = q.row.flatMap { r in scene.goal.band(r.lane).flatMap { reading($0, r.index) } }
        switch q {
        case .lane(let l): return .init(name: title(l))
        case .eye: return .init(name: "Hidden", value: lane.hidden)
        case .speaker: return .init(name: "Muted", value: lane.muted)
        case .lock: return .init(name: "Locked", value: lane.locked)
        case .name: return .init(name: row.map { r in [r.owner, r.title].compactMap { $0 }.joined(separator: " · ") } ?? "", selected: row.map { picked.contains($0.ref) } ?? false)
        case .value(_, _, let n):
            let parts = row?.texts.parts ?? []
            return .init(name: parts.count > 1 ? (n == 0 ? "X" : "Y") : "Value", value: parts.indices.contains(n) ? parts[n] : row?.texts.swatch.map { "\(RGBA($0).hex)" })
        case .previous: return .init(name: "Previous Keyframe", enabled: row?.before ?? false)
        case .diamond: return .init(name: "Keyframe at the Playhead", value: row?.here ?? false)
        case .next: return .init(name: "Next Keyframe", enabled: row?.after ?? false)
        }
    }

    private func cursor() {
        if case .value(let l, let i, _) = down?.part ?? over, let r = ref(l, i), let k = scene.blocks[r.clip]?.clip, !model.isLocked(k), let s = k.spec(r), s.kind == .number || s.kind == .angle || s.kind == .point { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
    }
    override func mouseMoved(with e: NSEvent) { over = part(at: convert(e.locationInWindow, from: nil)); cursor() }
    override func cursorUpdate(with e: NSEvent) { cursor() }
    override func mouseExited(with e: NSEvent) { if down == nil { over = nil } }
    override func scrollWheel(with e: NSEvent) { pane.scrollWheel(with: e) }
    override func magnify(with e: NSEvent) { pane.magnify(with: e) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(pane.lanes)
        let p = convert(e.locationInWindow, from: nil)
        guard let q = part(at: p) else { model.clearSelection(); return }
        over = q
        let r = q.row.flatMap { ref($0.lane, $0.index) }
        down = (q, p, r.map { model.value($0) } ?? .number(0), r, false)
        switch q {
        case .lane(let l): if e.clickCount == 2 { down = nil; rename(l) }
        // These wait for the button to be let go: they can be dragged, or clicked twice.
        case .name, .value: break
        case .diamond where e.modifierFlags.contains(.option): if let r { model.showExpression(r) }
        default: act(q, r)
        }
        tip()
    }

    /// What a click on a part does.
    func act(_ q: Part) { act(q, q.row.flatMap { ref($0.lane, $0.index) }) }
    private func act(_ q: Part, _ r: PropRef?, adding: Bool = false) {
        switch q {
        case .lane(let l): pane.selectLane(l, adding: adding)
        case .eye(let l): change(l, scene.comp.lane(l).hidden ? "Show Lane" : "Hide Lane") { $0.hidden.toggle() }
        case .speaker(let l): change(l, scene.comp.lane(l).muted ? "Unmute Lane" : "Mute Lane") { $0.muted.toggle() }
        case .lock(let l): change(l, scene.comp.lane(l).locked ? "Unlock Lane" : "Lock Lane") { $0.locked.toggle() }
        case .name: if let r { pick(r, adding: adding) }
        case .value(let l, let i, let n): if let r { type(r, l, i, n) }
        case .previous: if let r { model.jumpKey(r, -1) }
        case .diamond: if let r { model.toggleKey(r) }
        case .next: if let r { model.jumpKey(r, 1) }
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard var d = down, case .value(_, _, let n) = d.part, let r = d.ref, let k = scene.blocks[r.clip]?.clip, let s = model.spec(r, of: k) else { return }
        let p = convert(e.locationInWindow, from: nil)
        guard d.moved || abs(p.x - d.at.x) >= 2, s.kind == .number || s.kind == .angle || s.kind == .point else { return }
        guard d.moved || model.isFree(r) else { down = nil; return }
        if !d.moved { model.giveUp = { [weak self] in self?.down = nil; self?.model.cancelGesture() } }
        d.moved = true
        down = d
        let q = s.slider ?? s.range ?? 0...100, length = q.upperBound - q.lowerBound
        let step = (length < 2000 ? length / 400 : 1) * (e.modifierFlags.contains(.shift) ? 10 : (e.modifierFlags.contains(.option) ? 0.1 : 1))
        change(r, by: Double(p.x - d.at.x) * step, from: d.value, n, s, digits: s.digits + (e.modifierFlags.contains(.option) ? 1 : 0), gesture: "row value")
        pane.sync()
    }

    override func mouseUp(with e: NSEvent) {
        guard let d = down else { return }
        down = nil
        if d.moved { model.giveUp = nil; model.endGesture(); mouseMoved(with: e); return }
        switch d.part {
        case .name where e.clickCount == 2: if let r = d.ref { showCurve(r, adding: e.modifierFlags.contains(.shift)) }
        case .name, .value, .lane: if e.clickCount == 1 || d.part.row != nil { act(d.part, d.ref, adding: e.modifierFlags.adds) }
        default: break
        }
        mouseMoved(with: e)
    }

    /// Changes one number of a value, or both when they belong together. What is dragged gets as round as in the inspector, what is typed stays.
    private func adding(_ d: Double, to v: Value, _ n: Int, _ s: ParamSpec, digits: Int = 6) -> Value {
        let round = pow(10, Double(digits))
        func tidy(_ x: Double) -> Double { s.integer ? x.rounded() : (x * round).rounded() / round }
        guard case .point(let p) = v else { return .number(tidy(v.number + d)) }
        if s.isLinked, abs(p.x - p.y) < 1e-6 { let v = tidy(p.x + d); return .point(Vec2(v, v)) }
        if s.isLinked, abs(p.x) > 1e-6, abs(p.y) > 1e-6 {
            let k = ((n == 0 ? p.x : p.y) + d) / (n == 0 ? p.x : p.y)
            return .point(Vec2(tidy(p.x * k), tidy(p.y * k)))
        }
        return .point(n == 0 ? Vec2(tidy(p.x + d), p.y) : Vec2(p.x, tidy(p.y + d)))
    }

    /// Changes a value from what it was; the other selected clips change by as much.
    private func change(_ r: PropRef, by d: Double, from was: Value, _ n: Int, _ s: ParamSpec, digits: Int = 6, gesture: String? = nil) {
        let now = model.value(r), new = adding(d, to: was, n, s, digits: digits)
        func part(_ v: Value) -> Double { v.components.map { $0[min(n, $0.count - 1)] } ?? 0 }
        let step = part(new) - part(now)
        Held.by({ $0 + step }) { model.set(r, new, part: s.kind == .point && !s.isLinked ? n : nil, gesture: gesture) }
    }

    /// Selects a property by its name: all its keyframes, to ease, copy or delete them (not in a locked clip). With Shift next to others. The
    /// curve editor shows it too.
    private func pick(_ r: PropRef, adding: Bool) {
        guard let k = scene.blocks[r.clip]?.clip else { return }
        let mine = model.isLocked(k) ? [] : Set(k.prop(r).keys.map { KeyRef(r, $0.t) }), t = model.timeline
        if mine.isEmpty { if !model.selection.contains(r.clip) { model.select([r.clip]) } } else if !adding { model.keys = mine } else if mine.isSubset(of: model.keys) { model.keys.subtract(mine) } else { model.keys.formUnion(mine) }
        model.selectOwners()
        if model.panels.showCurves, !t.curves.isEmpty, !t.curves.contains(r) { t.curves = adding ? t.curves.union([r]) : [r] }
    }

    /// Rows of which all keyframes are selected.
    private var picked: Set<PropRef> = []
    func keysChanged() {
        let new = Set(model.keyGroups.filter { g in g.indexes.count == scene.blocks[g.prop.clip]?.clip.stored(g.prop)?.keys.count }.map(\.prop))
        if new != picked { picked = new; needsDisplay = true }
    }

    /// Shows a property's curve; with Shift next to those that are there.
    func showCurve(_ r: PropRef, adding: Bool = false) {
        let t = model.timeline
        if adding { if t.curves.contains(r) { t.curves.remove(r) } else { t.curves.insert(r) } } else if t.curves == [r], model.panels.showCurves { t.curves = []; model.panels.showCurves = false; return } else { t.curves = [r] }
        model.panels.showCurves = true
    }

    private func type(_ r: PropRef, _ l: Int, _ i: Int, _ n: Int) {
        guard let b = scene.layout.band(l), let s = scene.blocks[r.clip]?.clip.spec(r), model.isFree(r) else { return }
        let v = model.value(r)
        if s.kind == .toggle { model.set(r, .bool(!v.bool)); return }
        let row = rowRect(b, i), number = s.kind == .number || s.kind == .angle || s.kind == .point
        let now = v.components.map { $0[min(n, $0.count - 1)] } ?? 0
        let q = reading(b, i).map { valueRects($0, row).list } ?? [], end = q.indices.contains(n) ? q[n].maxX : HeadsView.valueEnd, w: CGFloat = number ? 52 : 92
        InlineField.show(in: self, CGRect(x: max(4, end - w + 3), y: row.minY - 1, width: w, height: 20), number ? Calc.text(now, digits: 3) : v.text, font: HeadsView.valueFonts[0], align: number ? .right : .left) { [weak self] text in
            guard let self, let text else { return }
            if !number { if let new = s.coerce(.text(text)) { self.model.set(r, new) }; return }
            let typed = s.unit == .percent ? Calc.percents(text) : text
            guard let x = Calc.value(typed, now: now), x != now else { return }
            if Calc.isChange(typed) { self.change(r, by: x - now, from: v, n, s) } else { self.model.set(r, self.adding(x - now, to: v, n, s), part: s.kind == .point && !s.isLinked ? n : nil) }
        }
    }

    // MARK: Lanes

    func change(_ l: Int, _ name: String, _ f: (inout Lane) -> Void) {
        model.editComp(name) { c in
            var lane = c.lane(l)
            f(&lane)
            c.lanes[l] = lane == Lane() ? nil : lane
        }
    }

    func rename(_ l: Int) {
        guard let b = scene.layout.band(l) else { return }
        InlineField.show(in: self, CGRect(x: 6, y: b.y - top + b.height / 2 - 11, width: bounds.width - 14, height: 22), title(l), font: HeadsView.laneFont) { [weak self] text in
            guard let self, let name = text?.trimmingCharacters(in: .whitespaces), name != self.title(l) else { return }
            self.change(l, "Rename Lane") { $0.name = name.isEmpty ? nil : name }
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        part(at: convert(e.locationInWindow, from: nil)).map(menu)
    }
    func menu(for q: Part) -> NSMenu {
        let menus = TimelineMenus(pane)
        if let row = q.row, let r = ref(row.lane, row.index) { return menus.row(r) }
        return menus.lane(q.lane)
    }
}
