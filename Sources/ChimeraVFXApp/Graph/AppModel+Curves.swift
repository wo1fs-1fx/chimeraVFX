import AppKit
import VFXCore

// What the curve editor does to keyframes and to the moves between them.

extension AppModel {
    /// The moves that selected keyframes stand for: between neighbors that are both selected. Without any, the one that leads to each of them
    /// (away from the first).
    static func moves(_ selected: [Int], of count: Int) -> [Int] {
        let set = Set(selected), between = selected.filter { set.contains($0 + 1) }
        return between.isEmpty ? Set(selected.map { max(0, $0 - 1) }).filter { $0 + 1 < count }.sorted() : between
    }

    /// Changes moves, property by property: the function gets the index of the keyframe a move starts at. In a gesture it always starts from what
    /// was there before.
    func editMoves(_ moves: [CurveState.Move], _ name: String, gesture: String? = nil, _ f: (inout Prop, Int, Bool) -> Void) {
        guard !moves.isEmpty else { return }
        let id = compID
        func work(_ p: inout Project) { _ = p.edit(id) { AppModel.change(&$0, moves, f) } }
        if let gesture { drag(name, gesture, work) } else { edit(name, work) }
    }

    /// The same change to a composition that is only tried out.
    static func change(_ c: inout Comp, _ moves: [CurveState.Move], _ f: (inout Prop, Int, Bool) -> Void) {
        for (r, list) in Dictionary(grouping: moves, by: \.prop) {
            guard let i = c.index(r.clip) else { continue }
            var p = c.clips[i].prop(r)
            let path = p.followsPath(c.clips[i].spec(r))
            for m in list where m.index + 1 < p.keys.count { f(&p, m.index, path) }
            c.clips[i].store(r, p)
        }
    }

    /// Like `editKeys`, but each step of a gesture starts from what was there before it. (For changes that leave the times alone.)
    func dragKeys(_ name: String, _ gesture: String, _ f: (inout Prop, [Int], Bool) -> Void) {
        let groups = keyGroups, id = compID
        guard !groups.isEmpty else { return }
        drag(name, gesture) { p in
            p.edit(id) { c in
                for g in groups {
                    guard let i = c.index(g.prop.clip) else { continue }
                    var q = c.clips[i].prop(g.prop)
                    f(&q, g.indexes.filter(q.keys.indices.contains), q.followsPath(c.clips[i].spec(g.prop)))
                    c.clips[i].store(g.prop, q)
                }
            }
        }
    }

    func setEase(_ e: EaseCurve, _ moves: [CurveState.Move], pasting: Bool = false) {
        editMoves(moves, pasting ? "Paste Ease" : "\(e.name) Curve") { p, i, path in p.setCurve(i, e, path: path) }
    }

    /// Puts a keyframe on a curve without changing the curve.
    func insertKey(_ r: PropRef, at t: Double) -> KeyRef? {
        guard let k = comp.clip(r.clip) else { return nil }
        let path = k.followsPath(r), near = tolerance
        var at: Double?
        change(r, "Add Keyframe") { p in at = p.keys[p.insertKey(t, path: path, tolerance: near)].t }
        return at.map { KeyRef(r, $0) }
    }

    /// Lets the selected keyframes stand still for a moment: speed 0 on both sides.
    func flattenKeys() {
        editKeys("Flatten Speed") { p, list, path in
            for i in list { for into in [true, false] { p.setEase(i, into: into, dims: Array(0..<4), speed: 0, path: path) } }
        }
    }

    /// Gives x and y of a position an ease each, or one for both along the path.
    func separate(_ r: PropRef, _ on: Bool) {
        change(r, on ? "Separate X and Y" : "Join X and Y") { $0.setSplit(on) }
    }

    func copyEase(_ m: CurveState.Move?) {
        guard let m, let k = comp.clip(m.prop.clip) else { return }
        let e = EaseShape(k.prop(m.prop), m.index, path: k.followsPath(m.prop)), b = AppModel.clipboard
        b.clearContents()
        b.setString(e.text, forType: .string)
        say("Copied the ease: \(e.curve.name)")
    }

    /// The ease on the pasteboard: one copied here, or a "cubic-bezier(…)" from anywhere.
    var copiedEase: EaseCurve? {
        guard let s = AppModel.clipboard.string(forType: .string), s.count < 80 else { return nil }
        return Easing.named(s.trimmingCharacters(in: CharacterSet(charactersIn: " ;\n\t")))
    }
}
