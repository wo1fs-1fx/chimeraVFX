import EditCore
import Foundation
import simd

/// Where clips lie in the frame, for handles, clicks on the picture and commands that arrange things.
/// Points are composition pixels with (0, 0) in the middle of the frame, y down, like `position`.
public enum Stage {
    /// The size of a clip's picture at 100 %, `t` seconds into it. nil for clips that have none.
    public static func size(_ clip: Clip, _ e: Evaluator, at t: Double) -> Vec2? {
        switch clip.kind {
        case .video, .image:
            guard let m = e.project.item(clip.media) else { return e.comp.size }
            return Geometry.fitted(Double(max(1, m.width)), Double(max(1, m.height)), clip.fit, in: e.comp.size)
        case .comp:
            guard let c = e.project.comp(clip.comp) else { return e.comp.size }
            return Geometry.fitted(Double(c.width), Double(c.height), clip.fit, in: e.comp.size)
        case .solid: return e.comp.size
        case .text, .shape:
            var v = e.values(clip, at: t)
            for p in ClipProps.transform { v.values[p.id] = nil }
            let s = clip.kind == .text ? TextDrawing.size(v) : ShapeDrawing.size(v)
            return s.x > 0.01 && s.y > 0.01 ? s : nil
        case .null: return Vec2(100, 100)
        case .adjustment, .audio: return nil
        }
    }

    /// Where a clip is at a time of the composition.
    public static func placement(_ clip: Clip, _ e: Evaluator, time: Double) -> Placement3D? {
        size(clip, e, at: time - clip.start).map { Geometry.placement(clip, size: $0, e, time: time) }
    }

    /// The part of its picture that is left after cropping, in picture coordinates.
    public static func cropped(_ clip: Clip, _ size: Vec2, _ e: Evaluator, at t: Double) -> (min: Vec2, max: Vec2) {
        guard ClipProps.crop.contains(where: { clip.props[$0.id] != nil }) else { return (size * -0.5, size * 0.5) }
        func v(_ id: String) -> Double { e.value(clip, id, at: t).number / 100 }
        return (Vec2((v("cropLeft") - 0.5) * size.x, (v("cropTop") - 0.5) * size.y), Vec2((0.5 - v("cropRight")) * size.x, (0.5 - v("cropBottom")) * size.y))
    }

    /// The clips under a point at a time, front to back.
    public static func hits(_ p: Vec2, _ e: Evaluator, time: Double, slack: Double = 0) -> [ID] {
        let c = e.comp
        let live = c.clips.filter { $0.contains(time) && $0.enabled && $0.kind.isVisual && $0.kind != .adjustment && !c.lane($0.lane).hidden && !c.lane($0.lane).locked && !$0.locked }
        return live.sorted { $0.lane == $1.lane ? $0.start > $1.start : $0.lane > $1.lane }.filter { k in
            let t = time - k.start
            guard e.value(k, "opacity", at: t).number > 0.5, let s = size(k, e, at: t), let q = Geometry.placement(k, size: s, e, time: time).unproject(p) else { return false }
            let b = cropped(k, s, e, at: t)
            return q.x >= b.min.x - slack && q.x <= b.max.x + slack && q.y >= b.min.y - slack && q.y <= b.max.y + slack
        }.map(\.id)
    }
}
