import Accelerate
import EditCore
import Foundation

/// A change of pitch that an effect asks for: how many semitones at each moment.
struct PitchShift {
    let effect: Effect, def: EffectDef
    /// Nothing moves it.
    let isFixed: Bool

    /// nil for effects that leave the pitch alone.
    init?(_ e: Effect, _ def: EffectDef) {
        let names = ["pitch": ["semitones", "fine"], "reverb": ["drop"]][e.type] ?? []
        let props = names.map { e.params[$0] ?? Prop(def.param($0)?.def ?? 0) }
        guard !names.isEmpty else { return nil }
        effect = e; self.def = def
        isFixed = !props.contains { $0.isAnimated }
        if isFixed, props.allSatisfy({ $0.value.number == 0 }) { return nil }
    }

    /// How many times higher it gets at `t` seconds into the clip.
    func ratio(_ clip: Clip, _ t: Double, _ evaluator: Evaluator) -> Double {
        func value(_ id: String) -> Double {
            guard let spec = def.param(id) else { return 0 }
            return evaluator.value(effect.params[id], spec, clip: clip, at: t, key: "\(clip.id).\(effect.id).\(id)").number
        }
        let semitones = effect.type == "pitch" ? value("semitones") + value("fine") / 100 : -value("drop")
        return pow(2, semitones / 12)
    }
}

/// The way through a sound whose pitch changes: it is stretched so much that playing it faster gives the pitch and the old length.
/// Sample n of the result lies at `result(n)` in the stretched sound.
final class PitchWarp: Warp {
    private static let step = 256
    private let first: Int
    private let ratio: (_ sample: Int) -> Double
    /// At every 256th sample from `first` on: the ratio, and how far the stretched sound is by then.
    private var ratios: [Double], places: [Double]

    init(from first: Int, _ ratio: @escaping (_ sample: Int) -> Double) {
        self.first = first; self.ratio = ratio
        ratios = [ratio(first)]
        places = [Double(first)]
    }

    private func grow(to i: Int) {
        while ratios.count <= i {
            let r = ratio(first + ratios.count * PitchWarp.step)
            places.append(places[places.count - 1] + (ratios[ratios.count - 1] + r) / 2 * Double(PitchWarp.step))
            ratios.append(r)
        }
    }

    func result(_ x: Double) -> Double {
        let u = (x - Double(first)) / Double(PitchWarp.step)
        guard u > 0 else { return places[0] + (x - Double(first)) * ratios[0] }
        let i = Int(u), k = u - Double(i)
        grow(to: i + 1)
        return places[i] + (ratios[i] * k + (ratios[i + 1] - ratios[i]) * k * k / 2) * Double(PitchWarp.step)
    }

    func source(_ t: Double) -> Double {
        guard t > places[0] else { return Double(first) + (t - places[0]) / ratios[0] }
        while places[places.count - 1] <= t { grow(to: ratios.count + 64) }
        var a = 0, b = places.count - 1
        while b - a > 1 { let m = (a + b) / 2; if places[m] <= t { a = m } else { b = m } }
        // The way from step to step is a parabola.
        let r = ratios[a], d = ratios[a + 1] - r, y = (t - places[a]) / Double(PitchWarp.step)
        let k = 2 * y / (r + (r * r + 2 * d * y).squareRoot())
        return Double(first) + (Double(a) + k) * Double(PitchWarp.step)
    }

    func speed(at t: Double) -> Double {
        let i = max(0, Int((source(t) - Double(first)) / Double(PitchWarp.step)))
        grow(to: i)
        return 1 / ratios[i]
    }
}

/// A sound at another pitch, at the same speed.
final class PitchReader: SampleSource {
    private let stretched: Stretcher, warp: Warp, varispeed = Varispeed()
    /// The ratio when it stays.
    private let steady: Double?

    init(_ source: SampleSource, _ ratio: Double) {
        steady = ratio
        warp = SteadyWarp(speed: 1 / ratio)
        stretched = Stretcher(source, warp)
    }
    init(_ source: SampleSource, _ warp: PitchWarp) {
        steady = nil
        self.warp = warp
        stretched = Stretcher(source, warp)
    }

    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        if let steady { return varispeed.read(stretched, from: Double(from) * steady, step: steady, count, l, r, wait: wait) }
        var whole = true
        withUnsafeTemporaryAllocation(of: Double.self, capacity: 128) { b in
            guard let at = b.baseAddress else { return }
            for i in stride(from: 0, to: count, by: 128) {
                let n = min(128, count - i)
                for j in 0..<n { at[j] = warp.result(Double(from + i + j)) }
                let speed = abs(at[n - 1] - at[0]) / Double(max(1, n - 1))
                if !varispeed.read(stretched, at: at, n, l + i, r + i, table: .table(for: speed, exact: false), wait: wait) { whole = false }
            }
        }
        return whole
    }
}
