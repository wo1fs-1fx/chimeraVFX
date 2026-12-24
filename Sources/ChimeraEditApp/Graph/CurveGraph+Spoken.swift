import AppKit
import EditCore

// The graph is drawn in one piece. VoiceOver finds its curves and their keyframes here, told in the same words as in the lanes above. Pressing
// one selects it, as a click does; the strip has its numbers then.

extension CurveGraph {
    override func accessibilityLabel() -> String? { speed ? "Speed Graph" : "Value Graph" }
    override func accessibilityChildren() -> [Any]? { spoken.list { lines.map(told) } }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? {
        guard let w = window, case .key(let id, let i, _) = hit(convert(w.convertPoint(fromScreen: p), from: nil)) else { return self }
        return told(id, i)
    }

    private func told(_ l: Line) -> HeardPart {
        let id = l.id, k = l.track, n = k.prop.keys.count
        let p = spoken.part("curve \(id)") {
            HeardPart(.list, "curve", in: self, at: { v in CGRect(x: 0, y: CurveGraph.ruler, width: v.bounds.width, height: v.bounds.height - CurveGraph.ruler) }) { v in
                guard let l = v.line(id) else { return .init() }
                let n = l.track.prop.keys.count
                return .init(name: v.title(l), value: (n == 1 ? "1 keyframe" : "\(n) keyframes") + (l.locked ? ", locked" : ""), selected: l.front)
            }
        }
        // Of very many only those in sight are told.
        p.inside = (n > 300 ? k.around(space.time(0) - l.start, space.time(bounds.width) - l.start).prefix(300) : k.prop.keys.indices).map { told(id, $0) }
        return p
    }

    private func told(_ id: CurveID, _ i: Int) -> HeardPart {
        /// The curve, as long as the keyframe is there.
        func now(_ v: CurveGraph) -> Line? { v.line(id).flatMap { $0.track.prop.keys.indices.contains(i) ? $0 : nil } }
        func choose(_ v: CurveGraph) -> Bool { now(v).map { v.choose($0, i) } ?? false }
        return spoken.part("\(speed ? "speed" : "value") \(id) \(i)") {
            HeardPart(.layoutItem, "keyframe", in: self, at: { v in
                guard let p = now(v).map({ v.spots($0, i)[0].at }) else { return .zero }
                return CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
            }, press: { _ = choose($0) }, menu: { $0.menu(.key(id, i, nil)) }, step: speed ? nil : { v, n in if choose(v), v.nudge(Double(n), big: false) { v.refresh() } }, more: [
                ("Easy Ease", { if choose($0) { $0.state.ease(into: true, out: true) } }),
                ("Move the Playhead to It", { v in if let l = now(v) { v.model.player.seek(l.start + l.track.prop.keys[i].t) } }),
            ]) { v in
                guard let l = now(v) else { return .init() }
                let t = l.track.prop.keys[i].t, what = v.words(l, i, t)
                return .init(name: what.isEmpty ? "Keyframe \(i + 1)" : what, value: "at \(v.model.comp.clock(l.start + t))", selected: v.isChosen(l, i), enabled: !l.locked)
            }
        }
    }
}
