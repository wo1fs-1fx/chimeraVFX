import EditAgent
import EditCore
import EditRender
import Foundation

/// One line of the panel. The whole panel is a single lazy list of them, so a clip with twelve effects costs no more than what shows of it.
enum PanelLine: Hashable {
    case title(Part)
    /// Air at the end of a part, and the line under it.
    case end(Part)
    case heading(PropRef.Owner, String)
    case setting(PropRef.Owner, String)
    /// A line of a ready-made title, by its number.
    case words(Int)
    /// What one of several texts says.
    case text(ID)
    /// What clips have besides their settings.
    case extra(Extra)
    /// Several clips by their edges.
    case lineUp
    case effect(ID), effectNote(ID), effectEnd(ID), addEffect
    case mask(ID), maskEnd(ID), noMasks

    enum Extra: Hashable { case fit, bars, parent, blend, matte, matteKind, speed, stretch, slowMotion, reverse, pitch, remap, shutter }

    /// The effect whose card it belongs to.
    var card: ID? {
        switch self {
        case .effect(let e), .effectNote(let e), .effectEnd(let e), .setting(.effect(let e), _), .heading(.effect(let e), _): return e
        default: return nil
        }
    }
}

extension PanelLine {
    /// How high it is, for most of them: what keeps their place until they come.
    var height: CGFloat {
        switch self {
        case .title: return 28
        case .heading(_, let t): return t.isEmpty ? 11 : 26
        case .effect, .mask: return 30
        case .addEffect: return 26
        case .setting, .words, .text, .extra, .lineUp: return Columns.row
        // (Words, whose height nobody knows, and ends, which don't wait.)
        case .effectNote, .noMasks, .end, .effectEnd, .maskEnd: return 0
        }
    }
    /// How much work it is, compared with the row of a setting.
    var rows: Int {
        switch self {
        case .end, .effectEnd, .maskEnd: return 0
        case .effect, .mask, .addEffect, .effectNote: return 2
        default: return 1
        }
    }
}

/// A line, and the row of the list that shows it.
struct PlacedLine: Identifiable, Equatable {
    let id: Int
    let line: PanelLine
    /// Lines with the same kind of controls have the same shape.
    let shape: String?
}

extension Desk {
    /// While one clip shows, its lines keep their rows, so parts fold and cards move as they should. The lines of another clip get the rows of those that go,
    /// where the controls are the same: changing what a row shows is much less work than making one.
    func place(_ lines: [PanelLine], of k: Clip) -> [PlacedLine] {
        if k.id == placed.clip, lines == placed.lines.map(\.line) { return placed.lines }
        var old = Dictionary(placed.lines.map { ($0.line, $0.id) }, uniquingKeysWith: { a, _ in a })
        var free: [String: [Int]] = [:]
        if k.id != placed.clip {
            let stay = Set(lines)
            // (From the end, because the last one is taken first.)
            for p in placed.lines.reversed() where !stay.contains(p.line) { if let s = p.shape { free[s, default: []].append(p.id) } }
        }
        let now = lines.map { l in
            let s = shape(l, k)
            if let r = old.removeValue(forKey: l) ?? s.flatMap({ free[$0]?.popLast() }) { return PlacedLine(id: r, line: l, shape: s) }
            placed.made += 1
            return PlacedLine(id: placed.made, line: l, shape: s)
        }
        placed.clip = k.id
        placed.lines = now
        return now
    }
    func row(of l: PanelLine) -> Int? { placed.lines.first { $0.line == l }?.id }

    /// From clip to clip of one kind the list stays where it is; another kind starts at the top, with what matters most for it.
    /// (A new list does that for certain. It is only made when the old one was scrolled away from its top.)
    func sheet(for kind: ClipKind) -> Int {
        if kind != sheet.kind {
            if let s = scroller, s.contentView.bounds.minY > 0.5 { sheet.number += 1 }
            sheet.kind = kind
        }
        return sheet.number
    }

    private func shape(_ l: PanelLine, _ k: Clip) -> String? {
        switch l {
        case .setting(let o, let id): return k.spec(PropRef(k.id, id, o))?.kind.rawValue
        case .heading: return "heading"
        case .text: return "text"
        case .effect: return "effect"
        case .effectEnd: return "effectEnd"
        default: return nil
        }
    }

    func isOpen(_ p: Part, _ k: Clip) -> Bool { folds[p.rawValue] ?? (p == .texts ? texts.count < 9 : !p.rare || used(p, k)) }

    /// Something in a part isn't as it comes.
    func used(_ p: Part, _ k: Clip) -> Bool {
        if p.settings(k.kind).contains(where: { !Desk.content.contains($0.id) && k.props[$0.id] != nil }) { return true }
        switch p {
        case .effects: return !k.effects.isEmpty
        case .masks: return !k.masks.isEmpty
        case .transform: return k.parent != nil || k.fit != .fit
        case .blending: return k.blend != .normal || k.matte != nil
        case .time: return k.speed != 1 || k.reversed || !k.keepPitch || k.slowMotion != .repeatFrames || k.props["timeRemap"] != nil
        case .blur: return k.motionBlur
        default: return false
        }
    }
    /// What a clip is, rather than how it is set: not counted as changed, and kept by a reset.
    static let content: Set<String> = ["text", "shape", "path"]

    /// Everything the panel shows for a clip, from top to bottom.
    func lines(_ k: Clip) -> [PanelLine] {
        var out: [PanelLine] = []
        // A gap only has a length, and a color when it should be one. Of a ready-made title the words come first, whatever it is made of.
        var parts = Timeline.isGap(k) ? [.solid] : Part.of(k.kind, mixed: title == nil && others.contains { $0.kind != k.kind })
        if texts.count > 1, let i = parts.firstIndex(of: .text) { parts.insert(.texts, at: i) }
        // Many videos have no sound to set.
        if !([k] + others).contains(where: hasSound) { parts.removeAll { $0 == .audio } }
        for p in parts {
            out.append(.title(p))
            if isOpen(p, k) { fill(&out, p, k) }
            out.append(.end(p))
        }
        return out
    }

    private func fill(_ out: inout [PanelLine], _ p: Part, _ k: Clip) {
        switch p {
        case .texts: out += texts.map { .text($0.id) }
        case .effects:
            for e in k.effects { fill(&out, e, k) }
            out.append(.addEffect)
        case .masks:
            for m in k.masks {
                out.append(.mask(m.id))
                guard model.mask == m.id else { continue }
                for s in ClipProps.mask where !(s.id == "path" && m.shape != .path) && !(m.shape == .path && ["center", "size", "rotation"].contains(s.id)) && !(s.id == "round" && m.shape != .rectangle) { out.append(.setting(.mask(m.id), s.id)) }
                out.append(.maskEnd(m.id))
            }
            if k.masks.isEmpty { out.append(.noMasks) }
        case .time:
            // (What shows between the frames stands right below what makes it slow.)
            let even = k.props["timeRemap"]?.keys.isEmpty ?? true, between = model.playsVideo(k) ? [PanelLine.extra(.slowMotion)] : []
            if even {
                out += [.extra(.speed), .extra(.stretch)] + between + [.extra(.reverse)]
                if hasSound(k) { out.append(.extra(.pitch)) }
            }
            out.append(.extra(.remap))
            if !even { out += [.setting(.clip, "timeRemap")] + between }
        case .blur: out.append(.extra(.shutter))
        case .blending:
            out.append(.extra(.blend))
            out += p.settings(k.kind).map { .setting(.clip, $0.id) }
            out.append(.extra(.matte))
            if k.matte != nil { out.append(.extra(.matteKind)) }
        default:
            var group = p.settings(k.kind).first?.group
            for s in p.settings(k.kind) where !idle(s.id, k) {
                if s.group != group { group = s.group; out.append(.heading(.clip, s.group)) }
                if s.id == "text", let t = title { out += t.preset.fields.indices.map { .words($0) } } else if s.id != "text" || texts.count < 2 { out.append(.setting(.clip, s.id)) }
            }
            if p == .transform {
                if k.kind == .video || k.kind == .image || k.kind == .comp { out.append(.extra(.fit)) }
                if model.hasBars(k) { out.append(.extra(.bars)) }
                out.append(.extra(.parent))
                if others.contains(where: { $0.spec("position") != nil }) { out.append(.lineUp) }
            }
        }
    }

    private func fill(_ out: inout [PanelLine], _ e: Effect, _ k: Clip) {
        out.append(.effect(e.id))
        guard !folded.contains(e.id) else { return }
        guard let d = EffectRegistry.shared[e.type] else { out += [.effectNote(e.id), .effectEnd(e.id)]; return }
        let owner = PropRef.Owner.effect(e.id)
        if d.id == ChimeraFX.effect || model.problems[e.id] != nil || model.notes[e.id] != nil || !lacks(e).isEmpty || explained.contains(e.id) || hasNoRoom(e, k) || repeats(e, k) || e.type == "reverb" && Timeline.slowedSpeed(k) != nil { out.append(.effectNote(e.id)) }
        var group = ""
        for s in d.allParams where s.kind != .look && holds(s.condition, owner, k) {
            // A look has a strength of its own: its mix would be the same again.
            if s.id == "mix", d.id == ChimeraFX.effect, e.params["mix"] == nil { continue }
            // The mix belongs to the effect as a whole, so it leaves the last group.
            if s.group != group, s.id != "mix" { group = s.group; if !group.isEmpty { out.append(.heading(owner, group)) } }
            if s.id == "mix", !group.isEmpty { out.append(.heading(owner, "")) }
            out.append(.setting(owner, s.id))
        }
        out.append(.effectEnd(e.id))
    }

    /// The beats or the sound an effect waits for that the timeline doesn't have yet.
    func lacks(_ e: Effect) -> Set<EffectNeed> { project?.missing(e, in: comp) ?? [] }
    /// An outline or a shadow around a picture that fills the frame.
    func hasNoRoom(_ e: Effect, _ k: Clip) -> Bool { project.map { Effects.hasNoRoom(e, on: k, $0, comp) } ?? false }

    func hasSound(_ k: Clip) -> Bool { model.hasSound(k) }

    /// Settings that do nothing as things are: the angle of a gradient without a second color, the corners of a box that isn't there.
    private func idle(_ id: String, _ k: Clip) -> Bool {
        guard k.props[id]?.isAnimated != true else { return false }
        func none(_ color: String) -> Bool { let p = k.prop(color); return !p.isAnimated && p.value.color.a <= 0 }
        func zero(_ n: String) -> Bool { let p = k.prop(n); return !p.isAnimated && p.value.number == 0 }
        func isOne(_ of: String...) -> Bool { of.contains(k.prop("shape").value.text) }
        switch id {
        // (What isn't closed has no inside.)
        case "fill", "fill2", "fillAngle":
            if isOne("line", "arrow", "arc") || isOne("path") && !k.prop("path").value.outline.closed { return true }
            return id == "fillAngle" && none("fill2")
        case "strokeColor": return zero("strokeWidth") || k.kind == .text && k.prop("strokeOnly").value.bool
        case "strokeOnly": return zero("strokeWidth")
        case "stroke": return zero("strokeWidth") && !isOne("line", "arrow", "arc")
        case "boxPadding", "boxRound", "boxPerLine": return none("boxColor")
        case "points": return !isOne("polygon", "star", "burst")
        case "inner": return !isOne("star", "ring", "burst")
        case "round": return isOne("ellipse", "ring", "line", "arrow", "arc", "path")
        case "path": return !isOne("path")
        case "gap": return zero("dash")
        default: return false
        }
    }

    /// The line a field is on.
    func line(of place: String, in lines: [PanelLine]) -> PanelLine? {
        guard let k = clip else { return nil }
        return lines.first { places([$0], k).contains(place) }
    }

    /// Puts a part back to how it comes. What the clip is (its text, its shape) stays.
    func reset(_ p: Part, _ k: Clip) {
        let ids = p.settings(k.kind).map(\.id).filter { !Desk.content.contains($0) }
        if p == .time { model.resetTime(); return }
        model.editClips("Reset \(p.title)") { k in
            for i in ids { k.props[i] = nil }
            switch p {
            case .transform: k.parent = nil; k.fit = .fit
            case .blending: k.blend = .normal; k.matte = nil
            case .blur: k.motionBlur = false
            default: break
            }
        }
    }

    /// The fields a line can be typed into, in order, for the Tab key.
    func places(_ lines: [PanelLine], _ k: Clip) -> [String] {
        lines.flatMap { l -> [String] in
            if case .words(let n) = l { return ["words \(n)"] }
            if case .text(let id) = l { return ["text \(id)"] }
            guard case .setting(let o, let id) = l, let s = k.spec(PropRef(k.id, id, o)) else { return [] }
            let n = "\(o) \(id)"
            switch s.kind {
            case .number, .angle, .color, .text: return [n]
            case .point:
                let r = PropRef(k.id, id, o), v = k.stored(r)?.value.point ?? s.def.point
                if s.isLinked, !unusual.contains(r), abs(v.x - v.y) < 1e-6 { return [n] }
                return s.isLinked || !PointRow.sizes.contains(id) ? [n + "X", n + "Y"] : [n + "W", n + "H"]
            default: return []
            }
        }
    }
}
