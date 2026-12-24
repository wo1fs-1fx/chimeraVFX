import Accelerate
import EditCore
import Foundation

extension Analysis {
    /// How loud a sound is over time, coarse enough to read, and what its parts are.
    public struct Energy: Sendable, Hashable, Codable {
        public enum Kind: String, Sendable, Codable { case quiet, build, loud }
        public struct Section: Sendable, Hashable, Codable {
            public let start: Double
            public let end: Double
            /// `build` gets louder all the way, usually up to a loud part.
            public let kind: Kind
            /// Its average, on the scale of `levels`.
            public let level: Double
        }
        /// Seconds from one level to the next: 0.5, more for long files.
        public let step: Double
        /// 0…1: 1 is the loudest part, 0 is silent or 36 decibels below it.
        public let levels: [Double]
        public let sections: [Section]
    }

    /// The loud and quiet parts of a sound, for matching the pace of an edit to the music.
    public static func energy(_ item: MediaItem, project: ID) throws -> Energy {
        let step = 0.5, block = 0.05
        var sums: [Float] = []
        // Weighted as the ear does it (ITU-R BS.1770): less bass, a little more of the highs.
        guard var ear = vDSP.Biquad(coefficients: LoudnessMeter.ear, channelCount: 1, sectionCount: 2, ofType: Float.self) else {
            throw CommandError("The sound can't be analyzed.")
        }
        var blocks = Framer(size: Int(block * 48_000), hop: Int(block * 48_000))
        func add(_ p: UnsafePointer<Float>) { var v: Float = 0; vDSP_measqv(p, 1, &v, vDSP_Length(Int(block * 48_000))); sums.append(v) }
        try MediaReading.sound(item, project: project, rate: 48_000) { x in
            ear.apply(input: x).withUnsafeBufferPointer { blocks.add($0, add) }
            return true
        }
        blocks.finish(add)
        // Over a second and a half around each moment, in decibels.
        let count = max(1, Int((Double(sums.count) * block / step).rounded(.up))), reach = Int(0.75 / block)
        let level = (0..<count).map { i -> Double in
            let c = Int((Double(i) + 0.5) * step / block), a = max(0, min(sums.count - 1, c - reach)), b = min(sums.count, c + reach)
            guard a < b else { return -100 }
            return 10 * log10(Double(sums[a..<b].reduce(0, +)) / Double(b - a) + 1e-10)
        }
        guard let top = level.max(), top > -75 else { return Energy(step: step, levels: level.map { _ in 0 }, sections: [Energy.Section(start: 0, end: Double(sums.count) * block, kind: .quiet, level: 0)]) }
        // Not more levels than somebody can read.
        let shown = level.map { (1 + ($0 - top) / 36).clamped(0, 1) }, together = (count + 599) / 600
        let few = stride(from: 0, to: count, by: together).map { i -> Double in let s = shown[i..<min(count, i + together)]; return s.reduce(0, +) / Double(s.count) }
        return Energy(step: step * Double(together), levels: few.map { ($0 * 100).rounded() / 100 }, sections: sections(level, step, sums, block, top))
    }

    private static func sections(_ db: [Double], _ step: Double, _ power: [Float], _ block: Double, _ top: Double) -> [Energy.Section] {
        let level = db.map { max($0, top - 36) }, n = level.count, length = Double(power.count) * block
        // The line between quiet and loud: where the two groups are each most alike inside. Even music is loud all along.
        let sorted = level.sorted(), low = sorted[n / 10], high = sorted[min(n - 1, n * 9 / 10)]
        var line = top - 100
        if high - low > 5 {
            var best = 0.0
            for cut in stride(from: low + 1, to: high, by: 0.5) {
                let a = level.filter { $0 < cut }, b = level.filter { $0 >= cut }
                guard !a.isEmpty, !b.isEmpty else { continue }
                let d = b.reduce(0, +) / Double(b.count) - a.reduce(0, +) / Double(a.count), v = Double(a.count) * Double(b.count) * d * d
                if v > best { best = v; line = cut }
            }
        }
        var kinds = level.map { $0 >= line ? Energy.Kind.loud : .quiet }
        // Builds: at least three seconds up, by 5 decibels or more, and not in one jump.
        var i = 0
        while i < n - 1 {
            var k = i, peak = level[i]
            while k + 1 < min(n, i + 240), level[k + 1] > peak - 0.6 { k += 1; if level[k] > peak { peak = level[k] } }
            // From where it begins to rise to where it is nearly at the top.
            k = (i...k).first { level[$0] >= peak - 1 } ?? k
            var a = i
            while a < k, level[a + 1] - level[i] < 0.6 { a += 1 }
            let rise: Double = level[k] - level[a]
            var jump = 0.0
            for j in a..<max(a, k) { jump = max(jump, level[min(k, j + 2)] - level[j]) }
            if Double(k - a) * step >= 3, rise >= 5, jump < rise * 0.6 { for j in a...k { kinds[j] = .build }; i = k + 1 } else { i += 1 }
        }
        var out: [(a: Int, b: Int, kind: Energy.Kind)] = []
        for (i, k) in kinds.enumerated() { if out.last?.kind == k { out[out.count - 1].b = i + 1 } else { out.append((i, i + 1, k)) } }
        // Parts of less than two seconds go to the neighbour that is most like them.
        while out.count > 1, let s = out.indices.filter({ Double(out[$0].b - out[$0].a) * step < 2 }).min(by: { out[$0].b - out[$0].a < out[$1].b - out[$1].a }) {
            func mean(_ p: (a: Int, b: Int, kind: Energy.Kind)) -> Double { level[p.a..<p.b].reduce(0, +) / Double(p.b - p.a) }
            let m = mean(out[s]), near = [s - 1, s + 1].filter { out.indices.contains($0) }.min { abs(mean(out[$0]) - m) < abs(mean(out[$1]) - m) } ?? s
            out[near] = (min(out[near].a, out[s].a), max(out[near].b, out[s].b), out[near].kind)
            out.remove(at: s)
            for i in out.indices.dropFirst().reversed() where out[i].kind == out[i - 1].kind { out[i - 1].b = out[i].b; out.remove(at: i) }
        }
        // The levels are too coarse to cut by: a part begins at the biggest jump nearby, best on a beat.
        func jump(_ k: Int, _ side: Int) -> Double {
            guard k >= side, k + side <= power.count else { return 0 }
            let before = Double(power[k - side..<k].reduce(0, +)) + 1e-9, after = Double(power[k..<k + side].reduce(0, +)) + 1e-9
            return 10 * log10(after / before)
        }
        let starts = out.map { p -> Double in
            let c = Int((Double(p.a) * step / block).rounded()), reach = Int(1.5 / block), second = Int(1 / block)
            guard p.a > 0, let k = (max(1, c - reach)...min(max(1, power.count - 1), c + reach)).max(by: { a, b in
                abs(jump(a, second)) + 0.3 * max(0, jump(a, 2)) < abs(jump(b, second)) + 0.3 * max(0, jump(b, 2))
            }) else { return 0 }
            return abs(jump(k, second)) > 3 ? Double(k) * block : Double(p.a) * step
        }
        return out.indices.map { i in
            let p = out[i], mean = level[p.a..<p.b].reduce(0, +) / Double(p.b - p.a)
            return Energy.Section(start: starts[i], end: i + 1 < out.count ? starts[i + 1] : length, kind: p.kind, level: ((1 + (mean - top) / 36) * 100).rounded() / 100)
        }
    }

    // MARK: Silence

    /// Quiet parts at least `minimum` seconds long, below `threshold` decibels, as seconds into the file. The words around them stay whole.
    public static func silences(_ item: MediaItem, project: ID, threshold: Double = -38, minimum: Double = 0.5) throws -> [ClosedRange<Double>] {
        // (Where a picture goes on after its sound has ended, it is silent.)
        let l = try levels(item, project: project), rest = max(0, Int(((item.duration - l.seconds) * 100).rounded()))
        return quiet(l.db + [Float](repeating: -120, count: rest), rest > 0 ? item.duration : l.seconds, threshold: threshold, minimum: minimum)
    }

    /// How loud it is in a recording while nobody speaks, and while somebody does, in decibels.
    public static func contrast(_ item: MediaItem, project: ID) throws -> (room: Double, voice: Double) {
        let sorted = try levels(item, project: project).db.filter { $0 > -90 }.sorted()
        return sorted.isEmpty ? (-90, -30) : (Double(sorted[sorted.count / 20]), Double(sorted[sorted.count * 9 / 10]))
    }

    /// The threshold that suits a recording: between the noise of the room and the voices. For when −38 decibels finds nothing, or too much.
    public static func quietThreshold(_ item: MediaItem, project: ID) throws -> Double {
        let (room, voice) = try contrast(item, project: project)
        return (room + (voice - room) * 0.4).rounded().clamped(-55, -20)
    }

    /// The level of a sound in steps of 10 ms, in decibels below full.
    static func levels(_ item: MediaItem, project: ID) throws -> (db: [Float], seconds: Double) {
        let rate = 16_000.0, size = 160
        var out: [Float] = [], count = 0, frames = Framer(size: size, hop: size)
        func add(_ p: UnsafePointer<Float>) {
            var mean: Float = 0, v: Float = 0
            // Without the constant part some recorders add.
            vDSP_meanv(p, 1, &mean, vDSP_Length(size))
            vDSP_measqv(p, 1, &v, vDSP_Length(size))
            out.append(10 * log10f(max(v - mean * mean, 1e-12)))
        }
        try MediaReading.sound(item, project: project, rate: rate) { frames.add($0, add); count += $0.count; return true }
        frames.finish(add)
        return (out, Double(count) / rate)
    }

    /// Quiet runs. Words fade in and out below the threshold: that part still belongs to them, down to where only the room is heard.
    static func quiet(_ level: [Float], _ seconds: Double, threshold: Double, minimum: Double) -> [ClosedRange<Double>] {
        let step = 0.01, line = Float(threshold), n = level.count
        /// Runs of the same kind, as (start, end, loud).
        func runs(_ x: [Bool]) -> [(a: Int, b: Int, loud: Bool)] {
            var out: [(a: Int, b: Int, loud: Bool)] = []
            for (i, v) in x.enumerated() { if let l = out.last, l.loud == v { out[out.count - 1].b = i + 1 } else { out.append((i, i + 1, v)) } }
            return out
        }
        var loud = level.map { $0 >= line }
        // A click of less than 40 ms alone in the quiet is no word.
        for r in runs(loud) where r.loud && r.b - r.a < 4 {
            if !loud[max(0, r.a - 20)..<r.a].contains(true), !loud[r.b..<min(n, r.b + 20)].contains(true) { for i in r.a..<r.b { loud[i] = false } }
        }
        return runs(loud).filter { !$0.loud }.compactMap { r in
            let room = max(level[r.a..<r.b].sorted()[(r.b - r.a) / 4], line - 20) + 4
            var a = r.a, b = r.b
            if a > 0 { while a < b, a - r.a < 30, level[a] > room { a += 1 }; a += 2 }
            if b < n { while b > a, r.b - b < 20, level[b - 1] > room { b -= 1 }; b -= 3 }
            let from = Double(a) * step, to = b == n ? seconds : Double(b) * step
            return to - from >= minimum - 1e-6 && to > from ? from...to : nil
        }
    }
}
