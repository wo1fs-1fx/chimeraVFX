import Accelerate
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import VFXCore

extension Analysis {
    /// A video in words: its shots with what they show, and where it looks best.
    public struct Footage: Sendable, Hashable, Codable {
        /// A shot, or a part of a long one in which about the same is to be seen.
        public struct Shot: Sendable, Hashable, Codable {
            public var start: Double
            public var end: Double
            /// What its clearest frame shows, and when that is.
            public var seen: Seen
            public var moment: Double
        }
        public struct Moment: Sendable, Hashable, Codable {
            public let time: Double
            /// 0…1
            public let score: Double
            /// "sharp, well lit, 2 faces, beach"
            public let why: String
        }
        public let shots: [Shot]
        /// The best moments, best first: sharp, well lit, with something to see.
        public let best: [Moment]
        /// What it shows altogether, most frequent first.
        public let labels: [String]

        /// The whole as a list to read.
        public var summary: String {
            func t(_ x: Double) -> String { String(format: "%.1f", x) }
            let list = shots.map { "\(t($0.start))–\(t($0.end)) s: \($0.seen.summary)" }
            return (list + (best.isEmpty ? [] : ["Best moments: " + best.map { "\(t($0.time)) s (\($0.why))" }.joined(separator: "; ")])).joined(separator: "\n")
        }
    }

    /// Looks at a video or a picture at many moments and tells what is in it. A minute of video takes a few seconds.
    public static func describe(_ item: MediaItem, project: ID) throws -> Footage {
        if item.kind == .image {
            guard let u = Places.file(item, project: project), let s = CGImageSourceCreateWithURL(u as CFURL, nil), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
            ] as CFDictionary) else { throw CommandError("The picture “\(item.name)” can't be read: \(item.path).") }
            let seen = see(c)
            return Footage(shots: [Footage.Shot(start: 0, end: 0, seen: seen, moment: 0)], best: [], labels: seen.labels.map(\.name))
        }
        let asset = try MediaReading.open(item, project: project)
        guard try !MediaReading.tracks(asset, .video).isEmpty else { throw CommandError("“\(item.name)” has no picture to describe. Use beats, energy or sounds for what can be heard.") }
        let length = try MediaReading.length(item, project: project)
        guard length > 0 else { throw CommandError("“\(item.name)” is empty.") }

        // Shots first, where that doesn't take minutes; long ones in parts.
        let cuts = try item.scenes ?? (length < 900 ? scenes(item, project: project) : [])
        let edges = [0] + cuts.filter { $0 > 0.05 && $0 < length - 0.05 }.sorted() + [length], every = max(3, length / 60)
        var looks: [(start: Double, end: Double, shot: Int)] = []
        for i in 0..<edges.count - 1 {
            let n = max(1, Int(((edges[i + 1] - edges[i]) / every).rounded()))
            for k in 0..<n { let d = (edges[i + 1] - edges[i]) / Double(n); looks.append((edges[i] + d * Double(k), edges[i] + d * Double(k + 1), i)) }
        }
        if looks.count > 240 { let all = looks; looks = (0..<240).map { all[$0 * all.count / 240] } }

        let found = Found(looks.count), workers = 4
        DispatchQueue.concurrentPerform(iterations: workers) { w in
            let g = MediaReading.stills(asset, 1280)
            for i in stride(from: w, to: looks.count, by: workers) {
                autoreleasepool {
                    let l = looks[i], at = (l.start + l.end) / 2
                    guard let c = MediaReading.still(g, at) else { return }
                    found.set(i, Footage.Shot(start: l.start, end: l.end, seen: see(c), moment: at))
                }
            }
        }
        var parts: [(part: Footage.Shot, shot: Int)] = []
        for (i, l) in looks.enumerated() { if let s = found.get(i) { parts.append((s, l.shot)) } }
        guard !parts.isEmpty else { throw CommandError("“\(item.name)” can't be read: no frame of it could be decoded.") }

        let best = moments(parts.map(\.part), item, project)
        // Neighbours in the same shot that show the same are one.
        var shots: [(part: Footage.Shot, shot: Int)] = []
        for p in parts {
            if let l = shots.last, l.shot == p.shot, alike(l.part.seen, p.part.seen) {
                shots[shots.count - 1].part.end = p.part.end
                if score(p.part.seen) > score(l.part.seen) { shots[shots.count - 1].part.seen = p.part.seen; shots[shots.count - 1].part.moment = p.part.moment }
            } else { shots.append(p) }
        }
        var counts: [String: Double] = [:]
        for p in parts { for l in p.part.seen.labels { counts[l.name, default: 0] += l.confidence * (p.part.end - p.part.start) } }
        let labels = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.filter { $0.value > length * 0.02 }.prefix(12).map(\.key)
        return Footage(shots: shots.map(\.part), best: best, labels: labels)
    }

    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Footage.Shot?]
        init(_ n: Int) { all = Array(repeating: nil, count: n) }
        func set(_ i: Int, _ s: Footage.Shot) { lock.lock(); all[i] = s; lock.unlock() }
        func get(_ i: Int) -> Footage.Shot? { lock.lock(); defer { lock.unlock() }; return all[i] }
    }

    private static func alike(_ a: Seen, _ b: Seen) -> Bool {
        let x = Set(a.labels.prefix(3).map(\.name)), y = Set(b.labels.prefix(3).map(\.name))
        return a.faces == b.faces && a.text == b.text && (x == y || x.intersection(y).count >= 2)
    }

    /// How good a frame is to show, 0…1.
    static func score(_ s: Seen) -> Double {
        let sharp = min(1, s.sharpness / 0.8), dim = (s.brightness - 0.55) / 0.45, light = max(0, 1 - dim * dim)
        let content = s.faces > 0 ? 1 : s.people > 0 ? 0.9 : (s.labels.first?.confidence ?? 0) * 0.7
        return 0.35 * sharp + 0.2 * light + 0.25 * (s.appeal ?? 0.6) + 0.2 * content
    }

    private static func moments(_ parts: [Footage.Shot], _ item: MediaItem, _ project: ID) -> [Footage.Moment] {
        var chosen: [Footage.Shot] = []
        for p in parts.sorted(by: { score($0.seen) > score($1.seen) }) where chosen.count < 5 && score(p.seen) > 0.35 {
            if !chosen.contains(where: { abs($0.moment - p.moment) < 1 }) { chosen.append(p) }
        }
        // Within half a second the sharpness can change a lot: the best frame nearby counts.
        let picked = chosen, found = Found(picked.count)
        DispatchQueue.concurrentPerform(iterations: picked.count) { i in
            var p = picked[i], n = 0, here = 0.0, best = 0.0, at = p.moment, near = Double.infinity
            try? MediaReading.pictures(item, project: project, width: 960, height: 540, from: max(p.start + 0.04, p.moment - 0.45), to: min(p.end - 0.04, p.moment + 0.45)) { b, t in
                n += 1
                guard n % 2 == 1 else { return true }
                let s = sharpness(b)
                if s > best + 0.005 { best = s; at = t }
                if abs(t - p.moment) < near { near = abs(t - p.moment); here = s }
                return true
            }
            if here > 0 { p.seen.sharpness = min(1, p.seen.sharpness * best / here); p.moment = at }
            found.set(i, p)
        }
        return picked.indices.compactMap(found.get).map { p in
            let s = p.seen
            var why = [s.sharpness > 0.55 ? "sharp" : s.sharpness > 0.3 ? "a little soft" : "blurred", s.brightness < 0.25 ? "dark" : s.brightness > 0.8 ? "very bright" : "well lit"]
            if s.faces > 0 { why.append(s.faces == 1 ? "1 face" : "\(s.faces) faces") }
            why += s.labels.prefix(2).map(\.name)
            return Footage.Moment(time: (p.moment * 1000).rounded() / 1000, score: (score(s) * 100).rounded() / 100, why: why.joined(separator: ", "))
        }.sorted { $0.score > $1.score }
    }

    private static func sharpness(_ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        var x = [Float](repeating: 0, count: w * h)
        x.withUnsafeMutableBufferPointer { o in for y in 0..<h { vDSP_vfltu8(p + y * row, 1, o.baseAddress! + y * w, 1, vDSP_Length(w)) } }
        return sharpness(x, w, h)
    }
}
