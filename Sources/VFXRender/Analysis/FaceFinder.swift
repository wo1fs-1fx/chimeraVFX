import CoreVideo
import Foundation
import VFXCore
import Vision

/// Where a face is in a picture, in parts of its width and height from the upper left corner.
public struct FacePlace: Sendable, Hashable {
    public var x: Double, y: Double
    /// Half of its width and height, from ear to ear and from the hair to the chin.
    public var across: Double, down: Double
    /// Radians clockwise.
    public var tilt: Double
    /// For so many frames it wasn't found, and is where it was before.
    var missing = 0
    public init(x: Double, y: Double, across: Double, down: Double, tilt: Double = 0) { self.x = x; self.y = y; self.across = across; self.down = down; self.tilt = tilt }

    var area: Double { across * down }
    /// How far apart two are: 1 when one has its middle on the edge of the other.
    func distance(_ o: FacePlace, aspect: Double) -> Double {
        let dx = (x - o.x) * aspect, dy = y - o.y
        return (dx * dx + dy * dy).squareRoot() / max(across * aspect, down, o.across * aspect, o.down, 1e-6)
    }
}

/// Finds faces and stays on them from frame to frame. Those that are turned away or half covered are found by the eyes and the nose of the
/// body they belong to. Takes about 10 ms for a frame, and nothing for one it has seen. Safe from every thread.
final class FaceFinder: @unchecked Sendable {
    /// So many at once.
    static let most = 24

    private struct Key: Hashable { let identity: Int, width: Int, height: Int }
    /// The last frame of a film that was looked at.
    private struct Track { let film: Int, number: Int, look: [UInt8], faces: [FacePlace] }

    private let lock = NSLock()
    private var known: [Key: [FacePlace]] = [:], order: [Key] = [], tracks: [Track] = []

    /// The largest comes first, and stays the first while others are about as large.
    /// - Parameter look: gets the picture upright, and a few hundred points of it to tell shots apart.
    func faces(of frame: SourceFrame, _ look: () throws -> (CVPixelBuffer, [UInt8])) throws -> [FacePlace] {
        // (One frame after the other, because each helps the next.)
        lock.lock(); defer { lock.unlock() }
        let key = Key(identity: frame.identity, width: frame.width, height: frame.height)
        if let k = known[key] { return k }
        let (pixels, points) = try autoreleasepool(invoking: look), (found, trouble) = autoreleasepool { Self.find(pixels) }
        var all = found.sorted { $0.area > $1.area }
        if let p = frame.place {
            let near = tracks.filter { $0.film == p.film && $0.number != p.number && abs($0.number - p.number) <= 8 }.min { abs($0.number - p.number) < abs($1.number - p.number) }
            if let t = near, SubjectFinder.difference(t.look, points) < 25 {
                // (While Vision fails nobody counts as gone.)
                all = Self.follow(t.faces, all, frames: trouble == nil ? abs(t.number - p.number) : 0, aspect: Double(frame.uprightWidth) / Double(max(1, frame.uprightHeight)))
            }
            tracks.removeAll { $0.film == p.film && abs($0.number - p.number) <= 8 }
            tracks.append(Track(film: p.film, number: p.number, look: points, faces: all))
            if tracks.count > 8 { tracks.removeFirst() }
        }
        all = Array(all.prefix(Self.most))
        if let trouble {
            // Not remembered: the next time it may work.
            if all.isEmpty { throw trouble }
            return all
        }
        known[key] = all
        order.append(key)
        if order.count > 40_000 { order.prefix(10_000).forEach { known[$0] = nil }; order.removeFirst(10_000) }
        return all
    }

    /// Goes on from the frame before: who trembles is held still, who moves is followed at once, and who isn't found for a moment is still there.
    static func follow(_ before: [FacePlace], _ found: [FacePlace], frames: Int, aspect: Double) -> [FacePlace] {
        var new = found, out: [FacePlace] = []
        for f in before {
            if let i = new.indices.min(by: { new[$0].distance(f, aspect: aspect) < new[$1].distance(f, aspect: aspect) }), case let d = new[i].distance(f, aspect: aspect), d < 0.9 + 0.25 * Double(frames - 1) {
                var n = new.remove(at: i)
                let k = min(1, 0.4 + 3 * d), s = min(1, 0.35 * Double(frames))
                n.x = f.x + (n.x - f.x) * k; n.y = f.y + (n.y - f.y) * k
                n.across = f.across + (n.across - f.across) * s; n.down = f.down + (n.down - f.down) * s
                n.tilt = f.tilt + (n.tilt - f.tilt) * s
                out.append(n)
            } else if f.missing + frames <= 15 {
                var h = f
                h.missing += frames
                out.append(h)
            }
        }
        out = out.filter { f in f.missing == 0 || !new.contains { $0.distance(f, aspect: aspect) < 1 } } + new
        if let i = out.indices.max(by: { out[$0].area < out[$1].area }), i > 0, before.isEmpty || out[i].area > out[0].area * 1.4 { out.insert(out.remove(at: i), at: 0) }
        return out
    }

    private static func find(_ b: CVPixelBuffer) -> (faces: [FacePlace], trouble: Error?) {
        let w = Double(CVPixelBufferGetWidth(b)), h = Double(CVPixelBufferGetHeight(b))
        let faces = VNDetectFaceRectanglesRequest(), bodies = VNDetectHumanBodyPoseRequest(), handler = VNImageRequestHandler(cvPixelBuffer: b)
        // (One that fails doesn't keep the other from answering.)
        var trouble: Error?
        for r in [faces, bodies] as [VNRequest] { do { try handler.perform([r]) } catch { trouble = error } }
        // Vision's boxes reach from the forehead to below the mouth.
        var out = (faces.results ?? []).filter { $0.confidence > 0.4 }.map { o -> FacePlace in
            let r = o.boundingBox
            return FacePlace(x: r.midX, y: 1 - r.midY - 0.05 * r.height, across: 0.61 * r.width, down: 0.69 * r.height, tilt: -(o.roll?.doubleValue ?? 0))
        }
        for o in bodies.results ?? [] {
            guard let points = try? o.recognizedPoints(.all) else { continue }
            let found = head { n in points[n].flatMap { $0.confidence > 0.3 ? Vec2($0.location.x * w, (1 - $0.location.y) * h) : nil } }
            guard let (at, size, tilt) = found else { continue }
            let head = FacePlace(x: at.x / w, y: at.y / h, across: 0.5 * size / w, down: 0.62 * size / h, tilt: tilt ?? 0)
            guard let i = out.indices.min(by: { out[$0].distance(head, aspect: w / h) < out[$1].distance(head, aspect: w / h) }), out[i].distance(head, aspect: w / h) < 1 else { out.append(head); continue }
            // (Both eyes tell better how it is tilted.)
            if let tilt { out[i].tilt = tilt }
        }
        return (out, trouble)
    }

    /// Where the face of a body is, how large, and how it is tilted when both eyes tell. Nil for a head seen from behind.
    static func head(_ at: (VNHumanBodyPoseObservation.JointName) -> Vec2?) -> (middle: Vec2, size: Double, tilt: Double?)? {
        /// How far apart two joints are, times how much larger a head is. 0 when one is missing.
        func far(_ a: Vec2?, _ b: Vec2?, _ k: Double) -> Double { if let a, let b { return (a - b).length * k } else { return 0 } }
        func mean(_ l: [Vec2]) -> Vec2 { Vec2(l.map(\.x).reduce(0, +) / Double(l.count), l.map(\.y).reduce(0, +) / Double(l.count)) }
        let left = at(.leftEye), right = at(.rightEye), nose = at(.nose), ears = [at(.leftEar), at(.rightEar)]
        let eyes: [Vec2] = [left, right].compactMap { $0 }, front: [Vec2] = eyes + [nose].compactMap { $0 }
        // Each of these tells how large a head is, seen from some side. A neck or an ear can belong to somebody else in a crowd, and then it says
        // far more than the nose and the eyes, or than all others.
        let own: Double = max(far(nose, left, 3.3), far(nose, right, 3.3))
        var sizes: [Double] = [far(nose, at(.neck), 0.95), far(left, right, 2.6), far(left, ears[0], 2.2), far(right, ears[1], 2.2)]
        if own > 0 { sizes = sizes.filter { $0 < 2.2 * own } + [own] }
        sizes = sizes.filter { $0 > 0 }.sorted(by: >)
        guard !front.isEmpty, let most = sizes.first else { return nil }
        let size = sizes.count > 1 && most > 2.5 * sizes[1] ? sizes[1] : most
        // (An ear from elsewhere doesn't pull the middle away.)
        let about = mean(front), near: [Vec2] = ears.compactMap { $0 }.filter { ($0 - about).length < size }
        let middle = mean(front + near), y: Double = eyes.isEmpty ? middle.y : mean(eyes).y + 0.16 * size
        var tilt: Double?
        if let left, let right, abs(left.x - right.x) > 0.15 * size { tilt = atan((left.y - right.y) / (left.x - right.x)) }
        return (Vec2(middle.x, y), size, tilt)
    }
}
