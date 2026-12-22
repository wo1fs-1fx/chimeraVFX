import Accelerate
import Foundation

/// Reads a sound between its samples, for speeds that change the pitch with them. A windowed sinc: 32 samples wide at normal
/// speed, wider when it goes faster, so that nothing too high for the new speed folds back down.
final class SincTable {
    let taps: Int
    let phases: Int
    private let rows: Samples

    private init(_ ratio: Double) {
        taps = 2 * Int((16 * ratio).rounded(.up))
        var p = 256
        while Double(p) > 512 / ratio, p > 8 { p /= 2 }
        phases = p
        rows = .allocate(capacity: (p + 1) * taps)
        for i in 0...p { rows.advanced(by: i * taps).copy(sincRow(fraction: Double(i) / Double(p), taps: taps, cutoff: 0.92 / ratio, beta: 8), taps) }
    }
    deinit { rows.deallocate() }

    private static let lock = NSLock()
    private static var made: [Double: SincTable] = [:]

    /// The table for a speed. `exact` makes one for just this speed, otherwise there are four in an octave.
    static func table(for rate: Double, exact: Bool) -> SincTable {
        let r = max(1, abs(rate).isFinite ? min(abs(rate), 128) : 1)
        let ratio = exact ? r : pow(2, (log2(r) * 4 - 0.01).rounded(.up) / 4)
        lock.lock(); defer { lock.unlock() }
        if let t = made[ratio] { return t }
        if made.count > 60 { made.removeAll() }
        let t = SincTable(ratio)
        made[ratio] = t
        return t
    }

    /// One sample between those of `l` and `r`, `at` samples from where they point.
    @inline(__always) func pick(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, at: Double, _ row: Samples, _ outL: Samples, _ outR: Samples) {
        let k = at.rounded(.down), x = (at - k) * Double(phases), j = Int(x)
        var w = Float(x - Double(j))
        let from = Int(k) - taps / 2 + 1, a = rows + j * taps
        if w == 0 {
            vDSP_dotpr(l + from, 1, a, 1, outL, vDSP_Length(taps))
            vDSP_dotpr(r + from, 1, a, 1, outR, vDSP_Length(taps))
        } else {
            vDSP_vintb(a, 1, a + taps, 1, &w, row, 1, vDSP_Length(taps))
            vDSP_dotpr(l + from, 1, row, 1, outL, vDSP_Length(taps))
            vDSP_dotpr(r + from, 1, row, 1, outR, vDSP_Length(taps))
        }
    }
}

/// Reads along a straight line or a curve through a sound.
final class Varispeed {
    private var held = Stereo(4096)
    private var row = Samples.allocate(capacity: 64)
    private var room = 64
    deinit { row.deallocate() }

    /// `count` samples: number i is the source at `start` + i * `step`.
    func read(_ s: SampleSource, from start: Double, step: Double, _ count: Int, _ l: Samples, _ r: Samples, table: SincTable? = nil, wait: Bool) -> Bool {
        let t = table ?? .table(for: step, exact: true), end = start + Double(count - 1) * step
        let (base, whole) = load(s, min(start, end), max(start, end), t.taps, wait)
        for i in 0..<count { t.pick(held.l, held.r, at: start + Double(i) * step - Double(base), row, l + i, r + i) }
        return whole
    }

    /// `count` samples along positions of their own.
    func read(_ s: SampleSource, at positions: UnsafePointer<Double>, _ count: Int, _ l: Samples, _ r: Samples, table t: SincTable, wait: Bool) -> Bool {
        var low = 0.0, high = 0.0
        vDSP_minvD(positions, 1, &low, vDSP_Length(count))
        vDSP_maxvD(positions, 1, &high, vDSP_Length(count))
        let (base, whole) = load(s, low, high, t.taps, wait)
        for i in 0..<count { t.pick(held.l, held.r, at: positions[i] - Double(base), row, l + i, r + i) }
        return whole
    }

    private func load(_ s: SampleSource, _ low: Double, _ high: Double, _ taps: Int, _ wait: Bool) -> (Int, Bool) {
        let a = Int(low.rounded(.down)) - taps / 2, n = Int(high.rounded(.down)) + taps / 2 + 2 - a
        if n > held.count { held = Stereo(n + n / 2) }
        if taps > room { row.deallocate(); row = .allocate(capacity: taps); room = taps }
        return (a, s.read(a, n, held.l, held.r, wait: wait))
    }
}
