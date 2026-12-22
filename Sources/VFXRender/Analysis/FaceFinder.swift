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
    public init(x: Double, y: Double, across: Double, down: Double, tilt: Double = 0) { self.x = x; self.y = y; self.across = across; self.down = down; self.tilt = tilt }

    var area: Double { across * down }
    /// The main one comes first: the largest. Of two that are about as large it is the left one, so that they don't take turns.
    static func isBefore(_ a: FacePlace, _ b: FacePlace) -> Bool { a.area * (1.3 - 0.3 * a.x) > b.area * (1.3 - 0.3 * b.x) }
    /// How far apart two are: 1 when one has its middle on the edge of the other.
    func distance(_ o: FacePlace, aspect: Double) -> Double {
        let dx = (x - o.x) * aspect, dy = y - o.y
        return (dx * dx + dy * dy).squareRoot() / max(across * aspect, down, o.across * aspect, o.down, 1e-6)
    }
    /// About as large: it can be the same one.
    func isLike(_ o: FacePlace) -> Bool { (0.25...4).contains(area / max(1e-9, o.area)) }
}

/// Finds faces and stays on them. Those that are turned away or half covered are found by the eyes and the nose of the body they belong to. Where
/// somebody isn't found, for a moment or at the edge of the picture, the frames up to 0.8 seconds before and after tell where the face is. That depends
/// on the film alone: a frame has its faces in the same places whether it is played in either direction, jumped to or exported.
/// Takes about 21 ms for a frame, half a second for the first one after a jump, and nothing for one it knows. Safe from every thread.
final class FaceFinder: @unchecked Sendable {
    /// So many at once.
    static let most = 24

    private struct Key: Hashable { let identity: Int, width: Int, height: Int }
    /// `lock` for what is known. It is signalled when somebody has looked at a frame.
    private let lock = NSCondition()
    private var photos: [Key: [FacePlace]] = [:], films: [FaceTracks] = []
    /// Several at a time are twice as fast as one after the other.
    private let helpers: OperationQueue = { let q = OperationQueue(); q.name = "vfx.faces"; q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated; return q }()

    /// The main one comes first.
    /// - Parameters:
    ///   - film: gets other pictures of the same film. Without it, only this one counts.
    ///   - quick: doesn't wait for the frames around it. `isSure` says whether all of them were known.
    ///   - look: gets the picture upright, and a small copy of it.
    /// - Throws: when Vision couldn't look at it, and nothing around it says who is there. The next time it may work.
    func faces(of frame: SourceFrame, film picture: FilmPictures?, quick: Bool, _ look: @escaping @Sendable (SourceFrame) throws -> (CVPixelBuffer, SmallPicture)) throws -> (list: [FacePlace], isSure: Bool) {
        guard let p = frame.place, let picture else { return try alone(frame, look) }
        let film = tracks(p, frame)
        lock.lock()
        let done = film.settled[p.number], before = film.last
        film.last = p.number
        lock.unlock()
        if let done { expect(film, after: p.number, before, picture, look); return (done, true) }
        let (own, trouble) = sight(film, p.number, { frame }, look)
        if own == nil, let trouble { throw trouble }
        lock.lock()
        let missing = quick ? [] : film.around(p.number).filter { film.sights[$0] == nil }
        lock.unlock()
        // (Also those somebody is looking at: that is waited for.)
        if !missing.isEmpty {
            helpers.addOperations(missing.map { n in let o = BlockOperation { [self] in _ = sight(film, n, { picture(n) }, look) }; o.queuePriority = .high; return o }, waitUntilFinished: true)
        }
        lock.lock()
        let isSure = film.isSure(p.number), list = Array(film.faces(p.number, passing: own).prefix(Self.most))
        if isSure { film.settled[p.number] = list }
        film.tidy()
        lock.unlock()
        expect(film, after: p.number, before, picture, look)
        if list.isEmpty, !isSure, let trouble { throw trouble }
        return (list, isSure)
    }

    /// When frames are asked for in a row, those that will count next are looked at meanwhile.
    private func expect(_ film: FaceTracks, after n: Int, _ before: Int?, _ picture: @escaping FilmPictures, _ look: @escaping @Sendable (SourceFrame) throws -> (CVPixelBuffer, SmallPicture)) {
        guard let before, n != before, abs(n - before) <= 6 * film.step else { return }
        // (With more than 30 pictures in a second also those between, which don't count for others.)
        let far = film.reach + 6, way = n > before ? 1 : -1, between = film.step > 1 ? (1...8).map { n + way * $0 }.filter { $0 >= 0 && $0 < film.count } : []
        let next = between + film.numbers(from: n, way, far).filter { !between.contains($0) }
        lock.lock()
        let missing = next.filter { film.sights[$0] == nil && !film.busy.contains($0) }
        lock.unlock()
        for m in missing where helpers.operationCount < 2 * far {
            helpers.addOperation { [self] in
                // (Nobody waits for it any more after a jump.)
                lock.lock()
                let isWanted = film.last.map { abs($0 - m) <= (far + 6) * film.step } ?? false
                lock.unlock()
                if isWanted { _ = sight(film, m, { picture(m) }, look) }
            }
        }
    }

    private func tracks(_ p: SourceFrame.Place, _ f: SourceFrame) -> FaceTracks {
        lock.lock(); defer { lock.unlock() }
        if let i = films.firstIndex(where: { $0.id == p.film }) { films.append(films.remove(at: i)) } else {
            films.append(FaceTracks(p, aspect: Double(f.uprightWidth) / Double(max(1, f.uprightHeight))))
            if films.count > 8 { films.removeFirst() }
        }
        return films.last!
    }

    /// What a frame shows by itself. Whoever comes first looks at it, others wait. When Vision fails it is only what was found nevertheless, and that isn't
    /// remembered: the next time it may work.
    private func sight(_ film: FaceTracks, _ n: Int, _ frame: () -> SourceFrame?, _ look: (SourceFrame) throws -> (CVPixelBuffer, SmallPicture)) -> (FaceTracks.Sight?, trouble: Error?) {
        lock.lock()
        while film.busy.contains(n) { lock.wait() }
        if let s = film.sights[n] { lock.unlock(); return (s, nil) }
        film.busy.insert(n)
        lock.unlock()
        var s: FaceTracks.Sight?, trouble: Error?
        autoreleasepool {
            do {
                guard let (pixels, small) = try frame().map(look) else { return }
                let found = Self.find(pixels, closer: [Self.quarters[n / film.step % 4]])
                s = FaceTracks.Sight(faces: found.faces, small: small); trouble = found.trouble
            } catch { trouble = error }
        }
        lock.lock()
        film.busy.remove(n)
        if trouble == nil { film.sights[n] = s }
        lock.broadcast()
        lock.unlock()
        return (s, trouble)
    }

    private func alone(_ frame: SourceFrame, _ look: (SourceFrame) throws -> (CVPixelBuffer, SmallPicture)) throws -> (list: [FacePlace], isSure: Bool) {
        let key = Key(identity: frame.identity, width: frame.width, height: frame.height)
        lock.lock()
        let there = photos[key]
        lock.unlock()
        if let there { return (there, true) }
        let found = try autoreleasepool { Self.find(try look(frame).0, closer: Self.quarters) }, all = Array(found.faces.sorted(by: FacePlace.isBefore).prefix(Self.most))
        if let trouble = found.trouble {
            if all.isEmpty { throw trouble }
            return (all, false)
        }
        lock.lock()
        if photos.count > 5000 { photos = [:] }
        photos[key] = all
        lock.unlock()
        return (all, true)
    }

    /// In the whole picture only faces that are higher than a sixteenth of it are found, in a part of it also those of half that height. In a film each
    /// frame takes a closer look at another one of these: whoever is found in it is followed through the frames between.
    private static let quarters = [(0, 0), (0.44, 0.44), (0.44, 0), (0, 0.44)].map { CGRect(x: $0.0, y: $0.1, width: 0.56, height: 0.56) }

    private static func find(_ b: CVPixelBuffer, closer parts: [CGRect]) -> (faces: [FacePlace], trouble: Error?) {
        let w = Double(CVPixelBufferGetWidth(b)), h = Double(CVPixelBufferGetHeight(b)), bodies = VNDetectHumanBodyPoseRequest(), handler = VNImageRequestHandler(cvPixelBuffer: b)
        let faces = ([CGRect(x: 0, y: 0, width: 1, height: 1)] + parts).map { r in let f = VNDetectFaceRectanglesRequest(); f.regionOfInterest = r; return f }
        // (One that fails doesn't keep the others from answering.)
        var trouble: Error?
        for r in faces + [bodies] as [VNRequest] { do { try handler.perform([r]) } catch { trouble = error } }
        var out: [FacePlace] = []
        for o in faces.flatMap({ $0.results ?? [] }) where o.confidence > 0.4 {
            // Vision's boxes reach from the forehead to below the mouth.
            let r = o.boundingBox, f = FacePlace(x: r.midX, y: 1 - r.midY - 0.05 * r.height, across: 0.61 * r.width, down: 0.69 * r.height, tilt: -(o.roll?.doubleValue ?? 0))
            if !out.contains(where: { $0.distance(f, aspect: w / h) < 0.7 }) { out.append(f) }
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
        let left = at(.leftEye), right = at(.rightEye), nose = at(.nose), neck = at(.neck), ears = [at(.leftEar), at(.rightEar)]
        let eyes: [Vec2] = [left, right].compactMap { $0 }, front: [Vec2] = eyes + [nose].compactMap { $0 }
        // Each of these tells how large a head is, seen from some side. A neck or an ear can belong to somebody else in a crowd, and then it says
        // far more than the nose and the eyes, or than all others.
        let own: Double = max(far(nose, left, 3.3), far(nose, right, 3.3))
        var sizes: [Double] = [far(nose, neck, 0.95), far(left, right, 2.6), far(left, ears[0], 2.2), far(right, ears[1], 2.2)]
        // (At the edge of the picture the nose is cut off, and the eye seems close to the ear.)
        if nose == nil { sizes += [far(left, neck, 0.86), far(right, neck, 0.86)] }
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
