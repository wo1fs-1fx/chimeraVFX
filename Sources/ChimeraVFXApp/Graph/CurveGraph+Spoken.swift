import AppKit
import VFXCore

// The graph is drawn in one piece. VoiceOver and other helpers find its keyframes here. Pressing one selects it, as a click does; the strip
// above has its numbers then.

extension CurveGraph {
    override func accessibilityLabel() -> String? { speed ? "Speed graph" : "Value graph" }

    override func accessibilityChildren() -> [Any]? {
        // Of very many only those in sight: nobody listens to thousands.
        let many = lines.reduce(0) { $0 + $1.track.prop.keys.count } > 400
        let all = lines.flatMap { l -> [SpokenKey.Place] in
            let list = many ? l.track.around(space.time(0) - l.start, space.time(bounds.width) - l.start) : l.track.prop.keys.indices
            return list.prefix(400).map { SpokenKey.Place(line: l.id, key: $0) }
        }
        // What was there before stays the same thing, or one would lose one's place.
        spoken = Dictionary(all.map { ($0, spoken[$0] ?? SpokenKey($0, self)) }, uniquingKeysWith: { a, _ in a })
        return all.compactMap { spoken[$0] }
    }

    override func accessibilitySelectedChildren() -> [Any]? { accessibilityChildren()?.filter { ($0 as? SpokenKey)?.isAccessibilitySelected() ?? false } }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let w = window, case .key(let id, let i, _) = hit(convert(w.convertPoint(fromScreen: point), from: nil)) else { return self }
        return spoken[SpokenKey.Place(line: id, key: i)] ?? self
    }
}

/// A keyframe of one curve.
final class SpokenKey: NSAccessibilityElement {
    struct Place: Hashable { let line: CurveID, key: Int }

    private weak var graph: CurveGraph?
    private let place: Place

    init(_ p: Place, _ g: CurveGraph) {
        place = p
        graph = g
        super.init()
        setAccessibilityParent(g)
        setAccessibilityRole(.button)
        setAccessibilityRoleDescription("keyframe")
    }

    /// Does something with it while it is still there.
    private func ask<T>(_ f: @MainActor (CurveGraph, CurveGraph.Line, Int) -> T) -> T? {
        MainActor.assumeIsolated { graph.flatMap { g in g.line(place.line).flatMap { l in l.track.prop.keys.indices.contains(place.key) ? f(g, l, place.key) : nil } } }
    }

    override func accessibilityFrame() -> NSRect {
        ask { g, l, i in let p = g.spots(l, i)[0].at; return NSAccessibility.screenRect(fromView: g, rect: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)) } ?? .zero
    }
    override func accessibilityLabel() -> String? { ask { g, l, i in "\(g.title(l)), \(i + 1) of \(l.track.prop.keys.count)" } }
    override func accessibilityValue() -> Any? {
        ask { g, l, i in
            let t = l.track.prop.keys[i].t
            return [g.words(l, i, t), "at " + g.model.comp.clock(l.start + t)].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
    override func isAccessibilitySelected() -> Bool { ask { $0.isChosen($1, $2) } ?? false }
    override func isAccessibilityEnabled() -> Bool { ask { _, l, _ in !l.locked } ?? false }
    override func accessibilityPerformPress() -> Bool { ask { $0.choose($1, $2) } ?? false }
    override func accessibilityPerformIncrement() -> Bool { ask { $0.choose($1, $2) && $0.nudge(1, big: false) } ?? false }
    override func accessibilityPerformDecrement() -> Bool { ask { $0.choose($1, $2) && $0.nudge(-1, big: false) } ?? false }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let all: [(String, @MainActor (CurveGraph) -> Void)] = [
            ("Easy Ease", { $0.state.ease(into: true, out: true) }), ("Linear", { $0.state.side(.linear) }), ("Hold", { $0.state.side(.hold) }), ("Delete", { $0.model.deleteKeys() }),
        ]
        return all.map { name, f in NSAccessibilityCustomAction(name: name) { [weak self] in self?.ask { g, l, i in if g.choose(l, i) { f(g); return true } else { return false } } ?? false } }
    }
}
