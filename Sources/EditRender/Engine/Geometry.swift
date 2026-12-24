import EditCore
import Foundation
import simd

/// Where a clip lies in the frame at a moment.
public struct Placement3D: Sendable {
    /// Picture coordinates (composition pixels, (0, 0) in the middle of the clip, y down) to the frame's (centered too), homogeneous.
    public let matrix: simd_double4x4
    /// The clip's picture in composition pixels, before scaling.
    public let size: Vec2

    /// A picture point in the frame, or nil behind the camera.
    public func project(_ p: Vec2) -> Vec2? {
        let h = matrix * SIMD4(p.x, p.y, 0, 1)
        return h.w > 1e-6 ? Vec2(h.x / h.w, h.y / h.w) : nil
    }

    /// Its corners in the frame (top left, top right, bottom right, bottom left), centered coordinates.
    public var corners: [Vec2]? {
        let w = size.x / 2, h = size.y / 2
        let c = [Vec2(-w, -h), Vec2(w, -h), Vec2(w, h), Vec2(-w, h)].compactMap { project($0) }
        return c.count == 4 ? c : nil
    }

    /// The 3×3 that takes frame coordinates back to the picture.
    var inverse: simd_double3x3 {
        let m = matrix
        return simd_double3x3(SIMD3(m[0].x, m[0].y, m[0].w), SIMD3(m[1].x, m[1].y, m[1].w), SIMD3(m[3].x, m[3].y, m[3].w)).inverse
    }

    /// Frame point (centered) → picture point. nil where only the part of its plane behind the camera would be.
    public func unproject(_ p: Vec2) -> Vec2? {
        let h = inverse * SIMD3(p.x, p.y, 1)
        return h.z > 1e-9 ? Vec2(h.x / h.z, h.y / h.z) : nil
    }

    /// The frame as the picture sees it: its middle and its size in picture coordinates. nil when a part of it is behind the camera.
    func view(of frame: Vec2) -> (middle: Vec2, size: Vec2)? {
        let w = frame.x / 2, h = frame.y / 2, c = [Vec2(-w, -h), Vec2(w, -h), Vec2(w, h), Vec2(-w, h)].compactMap(unproject), x = c.map(\.x), y = c.map(\.y)
        guard c.count == 4, let a = x.min(), let b = x.max(), let t = y.min(), let u = y.max() else { return nil }
        return (Vec2((a + b) / 2, (t + u) / 2), Vec2(b - a, u - t))
    }

    /// True when the picture covers the whole frame.
    public func covers(_ frame: Vec2) -> Bool {
        let w = frame.x / 2, h = frame.y / 2
        for c in [Vec2(-w, -h), Vec2(w, -h), Vec2(w, h), Vec2(-w, h)] {
            guard let p = unproject(c), abs(p.x) <= size.x / 2 + 0.51, abs(p.y) <= size.y / 2 + 0.51 else { return false }
        }
        return true
    }
}

public enum Geometry {
    static func float(_ m: simd_double3x3) -> simd_float3x3 { simd_float3x3(SIMD3<Float>(m[0]), SIMD3<Float>(m[1]), SIMD3<Float>(m[2])) }
    static func float(_ m: simd_double4x4) -> simd_float4x4 { simd_float4x4(SIMD4<Float>(m[0]), SIMD4<Float>(m[1]), SIMD4<Float>(m[2]), SIMD4<Float>(m[3])) }

    public static func translate(_ x: Double, _ y: Double, _ z: Double = 0) -> simd_double4x4 {
        simd_double4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(x, y, z, 1))
    }

    /// Turns around x, then y, then z, in degrees.
    public static func rotate(x: Double, y: Double, z: Double) -> simd_double4x4 {
        func m(_ a: Double) -> (Double, Double) { (cos(a * .pi / 180), sin(a * .pi / 180)) }
        let (cx, sx) = m(x), (cy, sy) = m(y), (cz, sz) = m(z)
        let rx = simd_double4x4(SIMD4(1, 0, 0, 0), SIMD4(0, cx, sx, 0), SIMD4(0, -sx, cx, 0), SIMD4(0, 0, 0, 1))
        let ry = simd_double4x4(SIMD4(cy, 0, -sy, 0), SIMD4(0, 1, 0, 0), SIMD4(sy, 0, cy, 0), SIMD4(0, 0, 0, 1))
        let rz = simd_double4x4(SIMD4(cz, sz, 0, 0), SIMD4(-sz, cz, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        return rz * ry * rx
    }

    /// The clip's own move, turn and scale, without its parent's.
    public static func local(_ clip: Clip, _ e: Evaluator, at t: Double) -> simd_double4x4 {
        // Adjustment clips and sounds have no place of their own; what hangs on them stays where it is.
        guard clip.spec("scale") != nil else { return matrix_identity_double4x4 }
        let p = e.value(clip, "position", at: t).point, a = e.value(clip, "anchor", at: t).point, s = e.value(clip, "scale", at: t).point
        let z = e.value(clip, "depth", at: t).number, k = e.value(clip, "skew", at: t).number
        let r = rotate(x: e.value(clip, "rotationX", at: t).number, y: e.value(clip, "rotationY", at: t).number, z: e.value(clip, "rotation", at: t).number)
        var skew = matrix_identity_double4x4
        skew[1][0] = -tan(k * .pi / 180)
        let scale = simd_double4x4(diagonal: SIMD4(s.x / 100, s.y / 100, 1, 1))
        return translate(p.x, p.y, z) * r * skew * scale * translate(-a.x, -a.y)
    }

    /// With all parents. `time` is in the composition.
    public static func world(_ clip: Clip, _ e: Evaluator, time: Double) -> simd_double4x4 {
        var m = local(clip, e, at: time - clip.start), seen: Set<ID> = [clip.id], up = clip.parent
        while let id = up, !seen.contains(id), let c = e.clip(id) {
            m = local(c, e, at: time - c.start) * m
            seen.insert(id)
            up = c.parent
        }
        return m
    }

    /// How far the camera is from the frame, in composition pixels (a 50 mm lens).
    public static func camera(_ c: Comp) -> Double { Double(max(c.width, c.height)) * 1.3889 }

    public static func placement(_ clip: Clip, size: Vec2, _ e: Evaluator, time: Double) -> Placement3D {
        var p = matrix_identity_double4x4
        p[2][3] = -1 / camera(e.comp)
        return Placement3D(matrix: p * world(clip, e, time: time), size: size)
    }

    /// The size a picture has in the frame at 100 % scale.
    public static func fitted(_ w: Double, _ h: Double, _ mode: FitMode, in frame: Vec2) -> Vec2 {
        guard w > 0, h > 0 else { return frame }
        switch mode {
        case .none: return Vec2(w, h)
        case .stretch: return frame
        case .fit:
            // Almost the frame's shape, like 854×480 or 1366×768: it fills it. Else two edges would show a dark line.
            let a = min(frame.x / w, frame.y / h), b = max(frame.x / w, frame.y / h), k = b < a * 1.01 ? b : a
            return Vec2(w * k, h * k)
        case .fill: let k = max(frame.x / w, frame.y / h); return Vec2(w * k, h * k)
        }
    }

    /// The largest the clip gets over its life (1 is 100 %), so its picture is drawn sharp enough once.
    static func largestScale(_ clip: Clip, _ e: Evaluator) -> Double {
        var k = 1.0, c: Clip? = clip, seen: Set<ID> = []
        while let x = c, !seen.contains(x.id) {
            seen.insert(x.id)
            defer { c = e.clip(x.parent) }
            guard x.spec("scale") != nil else { continue }
            let p = x.prop("scale")
            var m = p.keys.isEmpty ? max(abs(p.value.point.x), abs(p.value.point.y)) : p.keys.map { max(abs($0.v.point.x), abs($0.v.point.y)) }.max() ?? 100
            if p.expression != nil { m *= 1.25 }
            let z = x.prop("depth"), near = max(z.value.number, z.keys.map { $0.v.number }.max() ?? -.infinity)
            if near > 0 { m *= camera(e.comp) / max(1, camera(e.comp) - near) }
            k *= m / 100
        }
        return k
    }

    /// When a clip holds still the longest, in the composition: its start when nothing moves it, nil when something always does.
    static func rest(_ clip: Clip, _ e: Evaluator) -> Double? {
        var c: Clip? = clip, seen: Set<ID> = [], moving: [(clip: Clip, id: String)] = [], times = [clip.start, clip.end]
        while let x = c, !seen.contains(x.id) {
            seen.insert(x.id)
            for s in ClipProps.transform where s.id != "opacity" {
                guard let p = x.props[s.id], p.isAnimated else { continue }
                guard p.expression == nil else { return nil }
                moving.append((x, s.id))
                times += p.keys.map { x.start + $0.t }
            }
            c = e.clip(x.parent)
        }
        if moving.isEmpty { return clip.start }
        times = times.filter { $0 >= clip.start && $0 <= clip.end }.sorted()
        var best: Double?, longest = 0.15
        for (a, b) in zip(times, times.dropFirst()) where b - a > longest {
            let mid = (a + b) / 2, near = (b - a) * 0.01
            guard moving.allSatisfy({ m in
                let v = e.value(m.clip, m.id, at: mid - m.clip.start)
                return e.value(m.clip, m.id, at: a + near - m.clip.start) == v && e.value(m.clip, m.id, at: b - near - m.clip.start) == v
            }) else { continue }
            (best, longest) = (mid, b - a)
        }
        return best
    }

    /// How large its picture is drawn (1 is 100 %). Where it rests, one of its pixels is one of the frame's, so letters and edges are as sharp
    /// as they get. If it gets much larger than that on its way, it is drawn twice as large, or four times: then four of them make one exactly.
    static func drawnScale(_ clip: Clip, _ e: Evaluator, rest: Double?) -> Double {
        let most = largestScale(clip, e)
        guard let rest, !isStill(clip, e) else { return most }
        let m = world(clip, e, time: rest), near = camera(e.comp) / max(1, camera(e.comp) - m[3].z)
        let s = max(simd_length(SIMD3(m[0].x, m[0].y, m[0].z)), simd_length(SIMD3(m[1].x, m[1].y, m[1].z))) * near
        return s > 0.02 && most > s ? s * pow(2, max(0, (log2(most / s / 1.5)).rounded(.up))) : most
    }

    /// Moves a layer by less than a pixel, so that where it rests its pixels lie on the frame's (`pixels` for all of it): half a pixel beside
    /// them everything gets soft. It goes all the way like that, or it would jump where it stops. nil when that can't be: turned, or in between sizes.
    static func seat(_ p: Placement3D, picture: (width: Int, height: Int), frame: Vec2, pixels: (width: Int, height: Int)) -> (shift: Vec2, grow: Vec2)? {
        let m = p.matrix, w = m[3].w
        guard w > 0.01, max(abs(m[0].y), abs(m[1].x), abs(m[0].w), abs(m[1].w)) < 1e-9 else { return nil }
        func one(_ scale: Double, _ at: Double, _ size: Double, _ own: Int, _ all: Double, _ px: Int) -> (Double, Double)? {
            let k = Double(px) / all, wide = size * abs(scale) / w * k
            guard wide > 0.5 else { return nil }
            // How many of its pixels make one: 1, 2, 4 …
            let n = pow(2, max(0, log2(Double(own) / wide).rounded())), fit = Double(own) / n
            guard abs(fit - wide) < 0.75 else { return nil }
            let edge = Double(px) / 2 + at / w * k - fit / 2
            return ((edge.rounded() - edge) / k, fit / wide)
        }
        guard let x = one(m[0].x, m[3].x, p.size.x, picture.width, frame.x, pixels.width), let y = one(m[1].y, m[3].y, p.size.y, picture.height, frame.y, pixels.height) else { return nil }
        return (Vec2(x.0, y.0), Vec2(x.1, y.1))
    }

    /// True when nothing moves the clip over time.
    static func isStill(_ clip: Clip, _ e: Evaluator) -> Bool {
        var c: Clip? = clip, seen: Set<ID> = []
        while let x = c, !seen.contains(x.id) {
            seen.insert(x.id)
            if ClipProps.transform.contains(where: { $0.id != "opacity" && (x.props[$0.id]?.isAnimated ?? false) }) { return false }
            c = e.clip(x.parent)
        }
        return true
    }
}
