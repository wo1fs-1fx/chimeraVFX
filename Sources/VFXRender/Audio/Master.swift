import Accelerate
import Foundation
import VFXCore

/// Keeps the sum from clipping. Below -1 dB nothing is touched at all. It looks 5 ms ahead, so it is quiet enough before a peak arrives,
/// and lets go slowly enough not to be heard.
final class Limiter {
    /// Samples it looks at together, and how many of these steps it sees ahead.
    private static let step = 64, ahead = 4
    static let threshold: Float = 0.891, ceiling: Float = 0.977
    /// Back up by 50 dB a second.
    private static let release = Float(pow(10, 50 * Double(step) / Mixer.rate / 20))
    /// Seconds after which it has forgotten what was before.
    static let memory = 0.35

    /// The gain of the last steps, and of what is coming.
    private var past = [Float](repeating: 1, count: ahead)
    private var level: Float = 1

    /// The gain that brings a peak under the ceiling, softly from the threshold on.
    static func gain(_ peak: Float) -> Float {
        guard peak > threshold else { return 1 }
        let room = ceiling - threshold
        return (threshold + room * tanhf((peak - threshold) / room)) / peak
    }

    /// Works on a block in place. `next` is the block after it.
    func run(_ now: Stereo, _ next: Stereo, _ count: Int) {
        let step = Limiter.step, ahead = Limiter.ahead, n = count / step
        func need(_ s: Stereo, _ i: Int) -> Float { Limiter.gain(max((s.l + i * step).peak(step), (s.r + i * step).peak(step))) }
        let needs = (0..<n).map { need(now, $0) } + (0..<ahead).map { need(next, $0) }
        if level == 1, past.allSatisfy({ $0 == 1 }), needs.allSatisfy({ $0 == 1 }) { return }
        // The mean of the last few gains is a ramp that is down in time, because each of them knows what comes.
        var a = past.reduce(0, +) / Float(ahead)
        for i in 0..<n {
            level = min(needs[i...(i + ahead)].min() ?? 1, level * Limiter.release, 1)
            past.removeFirst()
            past.append(level)
            let b = past.reduce(0, +) / Float(ahead)
            if a != 1 || b != 1 {
                var g = a, d = (b - a) / Float(step)
                let l = now.l + i * step, r = now.r + i * step
                vDSP_vrampmul2(l, r, 1, &g, &d, l, r, 1, vDSP_Length(step))
            }
            a = b
        }
    }
}

/// The finished sound from some moment on: a source, block by block, kept from clipping.
final class MasterSession {
    /// Adds a block that starts at a sample. Blocks are asked for in order. False when something isn't decoded yet and was left silent.
    typealias Source = (_ first: Int, _ l: Samples, _ r: Samples) -> Bool

    /// What it plays, when that is a composition at its own speed.
    let plan: SoundPlan?
    /// The sample that comes out next.
    private(set) var position: Int
    private let source: Source
    private let limiter = Limiter()
    private var now = Stereo(MixSession.size), next = Stereo(MixSession.size)
    private var nowIsWhole = true, nextIsWhole = true
    /// Where the block after `next` starts, and how much of `now` has been given out.
    private var ahead: Int, used = 0
    /// The loudest sample on each side before the limiter, since it was last asked for.
    private var peaks: (Float, Float) = (0, 0)

    init(at sample: Int, plan: SoundPlan? = nil, _ source: @escaping Source) {
        let size = MixSession.size
        position = sample
        self.plan = plan
        self.source = source
        // A little earlier, so that the limiter is where it would be.
        ahead = (sample.floored(by: size) - Int(Limiter.memory * Mixer.rate) / size - 1) * size
        load()
        while ahead - size <= sample { step() }
        used = sample - (ahead - 2 * size)
        peaks = (now.l.peak(size), now.r.peak(size))
    }

    convenience init(_ plan: SoundPlan, at sample: Int, _ pool: SourcePool, waits: Bool) {
        var mix: MixSession?
        self.init(at: sample, plan: plan) { first, l, r in
            let m = mix ?? MixSession(plan, at: first, pool, waits: waits)
            mix = m
            return m.next(l, r)
        }
    }

    private func load() {
        next.clear()
        nextIsWhole = source(ahead, next.l, next.r)
        ahead += MixSession.size
    }

    private func step() {
        swap(&now, &next)
        nowIsWhole = nextIsWhole
        load()
        peaks = (max(peaks.0, now.l.peak(MixSession.size)), max(peaks.1, now.r.peak(MixSession.size)))
        limiter.run(now, next, MixSession.size)
        used = 0
    }

    /// False when something isn't decoded yet and was left silent.
    @discardableResult func read(_ count: Int, _ l: Samples, _ r: Samples) -> Bool {
        var done = 0, whole = true
        while done < count {
            if used == MixSession.size { step() }
            let n = min(count - done, MixSession.size - used)
            (l + done).copy(now.l + used, n)
            (r + done).copy(now.r + used, n)
            if !nowIsWhole { whole = false }
            used += n
            done += n
        }
        position += count
        return whole
    }

    /// The loudest samples of the blocks since the last call. Above 1 the sum would have clipped.
    func takePeaks() -> (Float, Float) { defer { peaks = (0, 0) }; return peaks }
}
