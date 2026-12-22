import Accelerate
import Foundation

typealias Samples = UnsafeMutablePointer<Float>

/// Sound that can be read at any position, counted in samples (48,000 a second) from its start. Outside of it there is silence.
protocol SampleSource: AnyObject {
    /// Fills `count` samples from `from` on. With `wait` it waits for what isn't decoded yet; without, that part stays silent
    /// for now and the answer is false.
    @discardableResult func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool
}

/// A row of left and one of right samples.
final class Stereo: @unchecked Sendable {
    let l: Samples, r: Samples
    let count: Int

    init(_ count: Int) {
        self.count = max(1, count)
        l = .allocate(capacity: self.count)
        r = .allocate(capacity: self.count)
        clear()
    }
    deinit { l.deallocate(); r.deallocate() }

    func clear(_ from: Int = 0, _ n: Int? = nil) {
        let n = n ?? count - from
        guard n > 0 else { return }
        vDSP_vclr(l + from, 1, vDSP_Length(n))
        vDSP_vclr(r + from, 1, vDSP_Length(n))
    }

    /// Moves everything from `n` on to the front, with silence behind it.
    func drop(_ n: Int) {
        guard n > 0 else { return }
        guard n < count else { clear(); return }
        for p in [l, r] { memmove(p, p + n, (count - n) * MemoryLayout<Float>.stride) }
        clear(count - n, n)
    }
}

extension Samples {
    func copy(_ from: UnsafePointer<Float>, _ n: Int) { if n > 0 { memcpy(self, from, n * MemoryLayout<Float>.stride) } }
    func clear(_ n: Int) { if n > 0 { vDSP_vclr(self, 1, vDSP_Length(n)) } }
    /// self += x * gain
    func add(_ x: UnsafePointer<Float>, _ n: Int, gain: Float = 1) {
        var g = gain
        vDSP_vsma(x, 1, &g, self, 1, self, 1, vDSP_Length(n))
    }
    func scale(_ gain: Float, _ n: Int) {
        var g = gain
        vDSP_vsmul(self, 1, &g, self, 1, vDSP_Length(n))
    }
    func multiply(_ by: UnsafePointer<Float>, _ n: Int) { vDSP_vmul(self, 1, by, 1, self, 1, vDSP_Length(n)) }
    func peak(_ n: Int) -> Float {
        var p: Float = 0
        vDSP_maxmgv(self, 1, &p, vDSP_Length(n))
        return p
    }
}

extension Int {
    /// Division that rounds down, also below zero.
    func floored(by d: Int) -> Int { self >= 0 ? self / d : -((-self + d - 1) / d) }
}

/// The Kaiser window at x (-1…1).
func kaiser(_ x: Double, _ beta: Double) -> Double {
    func bessel(_ v: Double) -> Double {
        var sum = 1.0, term = 1.0, k = 1.0
        while term > sum * 1e-12 { term *= (v / 2 / k) * (v / 2 / k); sum += term; k += 1 }
        return sum
    }
    return abs(x) >= 1 ? 0 : bessel(beta * (1 - x * x).squareRoot()) / bessel(beta)
}

/// One row of a low-pass filter for reading between samples: `taps` weights for the samples around a point that lies
/// `fraction` after the middle one. `cutoff` 1 keeps everything the input's rate can carry. The weights add up to 1.
func sincRow(fraction: Double, taps: Int, cutoff: Double, beta: Double) -> [Float] {
    let half = taps / 2
    var row = (0..<taps).map { k -> Double in
        let d = Double(k - half + 1) - fraction, x = Double.pi * d * cutoff
        return (abs(x) < 1e-9 ? 1 : sin(x) / x) * kaiser(d / Double(half), beta)
    }
    let sum = row.reduce(0, +)
    for i in row.indices { row[i] /= sum }
    return row.map { Float($0) }
}
