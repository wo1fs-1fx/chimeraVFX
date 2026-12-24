import Accelerate
import EditCore
import Foundation

/// What a clip plays at each moment of the composition: its source at its speed, forwards, backwards, or along its time curve.
/// It has no memory, so any moment can be asked for in any order.
final class ClipReader {
    private enum Way {
        /// Sample i of the composition is sample i + offset of the source: exact copies.
        case forwards(Int)
        /// … or offset - i.
        case backwards(Int)
        /// Between the samples: start + i * step.
        case line(Double, Double)
        /// Along a time remap: the second of the source for each second of the clip.
        case curve((Double) -> Double)
    }
    private let source: SampleSource
    private let way: Way
    private let start: Double, pitch: Double
    private let varispeed = Varispeed()

    /// `pitch` 2 is an octave higher. `stretch` gives the source at another speed with its pitch kept. A time remap can have an expression,
    /// which the evaluator works out.
    init(_ clip: Clip, _ source: SampleSource, pitch: Double = 1, _ evaluator: Evaluator, stretch: (_ speed: Double) -> SampleSource) {
        let rate = Mixer.rate, c = clip
        start = c.start
        self.pitch = pitch
        if let p = c.props["timeRemap"], p.isAnimated {
            self.source = pitch == 1 ? source : stretch(1 / pitch)
            way = .curve { evaluator.sourceTime(c, at: $0) }
            return
        }
        // Playing it faster changes the pitch. The rest of the speed comes from stretching it before that.
        let step = (c.keepPitch ? 1 : c.speed) * pitch, speed = c.speed / step
        let isSame = abs(speed - 1) < 1e-9
        self.source = isSame ? source : stretch(speed)
        let from = isSame ? c.sourceIn : c.sourceIn / speed
        func whole(_ t: Double) -> Int { Int((t * rate).rounded()) }
        // Backwards, the last sample of the part comes first.
        if step == 1 {
            way = c.reversed ? .backwards(whole(from + c.duration + c.start) - 1) : .forwards(whole(from - c.start))
        } else {
            way = c.reversed ? .line((from + (c.duration + c.start) * step) * rate - step, -step) : .line((from - c.start * step) * rate, step)
        }
    }

    /// `count` samples of the composition from sample `from` on. False when some of the source isn't decoded yet.
    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        switch way {
        case .forwards(let offset): return source.read(from + offset, count, l, r, wait: wait)
        case .backwards(let offset):
            let whole = source.read(offset - from - count + 1, count, l, r, wait: wait)
            vDSP_vrvrs(l, 1, vDSP_Length(count))
            vDSP_vrvrs(r, 1, vDSP_Length(count))
            return whole
        case .line(let a, let step): return varispeed.read(source, from: a + Double(from) * step, step: step, count, l, r, wait: wait)
        case .curve(let time): return follow(time, from, count, l, r, wait)
        }
    }

    /// Reads along the curve in small steps. Where it stands still, or jumps, there is nothing to hear.
    private func follow(_ time: (Double) -> Double, _ from: Int, _ count: Int, _ l: Samples, _ r: Samples, _ wait: Bool) -> Bool {
        let step = 128, first = from.floored(by: step), final = (from + count - 1).floored(by: step)
        // (A curve from a file can lead anywhere.)
        func place(_ i: Int) -> Double { time(Double(i * step) / Mixer.rate - start).clamped(-1e6, 1e6) * Mixer.rate * pitch }
        let points = ((first - 1)...(final + 2)).map(place)
        var whole = true
        let at = UnsafeMutablePointer<Double>.allocate(capacity: step), a = Stereo(step)
        defer { at.deallocate() }
        func loud(_ i: Int) -> Float { // of the way between points i and i + 1, by its speed
            let v = abs(points[i + 1] - points[i]) / Double(step) / pitch
            return Float(max(0, min(1, (v - 0.03) / 0.09)) * max(0, min(1, (32 - v) / 8)))
        }
        for k in first...final {
            let i = k - first + 1, p0 = points[i], p1 = points[i + 1]
            // The loudness at both ends: that of the slower (or wilder) side, so that jumps are never heard.
            let g0 = min(loud(i - 1), loud(i)), g1 = min(loud(i), loud(min(i + 1, points.count - 2)))
            let x = max(from, k * step), n = min(from + count, (k + 1) * step) - x
            let outL = l + (x - from), outR = r + (x - from)
            if g0 == 0 && g1 == 0 { outL.clear(n); outR.clear(n); continue }
            // A curve through the points that keeps its slopes, so that the pitch glides instead of stepping.
            let m0 = (p1 - points[i - 1]) / 2, m1 = (points[i + 2] - p0) / 2
            let isSmooth = loud(i - 1) == 1 && loud(i) == 1 && loud(min(i + 1, points.count - 2)) == 1
            for j in 0..<step {
                let u = Double(j) / Double(step)
                if isSmooth {
                    let u2 = u * u, u3 = u2 * u
                    let a = (2 * u3 - 3 * u2 + 1) * p0 + (u3 - 2 * u2 + u) * m0
                    at[j] = a + (3 * u2 - 2 * u3) * p1 + (u3 - u2) * m1
                } else { at[j] = p0 + (p1 - p0) * u }
            }
            let rate = abs(p1 - p0) / Double(step)
            if !varispeed.read(source, at: at, step, a.l, a.r, table: .table(for: rate, exact: false), wait: wait) { whole = false }
            if g0 != 1 || g1 != 1 {
                var g = g0, d = (g1 - g0) / Float(step)
                vDSP_vrampmul2(a.l, a.r, 1, &g, &d, a.l, a.r, 1, vDSP_Length(step))
            }
            outL.copy(a.l + (x - k * step), n)
            outR.copy(a.r + (x - k * step), n)
        }
        return whole
    }
}
