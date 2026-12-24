import Accelerate
import EditCore
import Foundation

// Sound effects that change the color of a sound: filters, saturation, stereo.

final class EqualizerUnit: SoundUnit {
    private let filters = Filters(3)

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        filters.set(m) { p in
            [.lowShelf(p["lowFrequency"], p["low"]), .peak(p["midFrequency"], p["mid"], octaves: p["midWidth"]), .highShelf(p["highFrequency"], p["high"])]
        }
        filters.run(l, r)
        SoundUnit.scale(l, r, SoundUnit.gain(m.from["gain"]), SoundUnit.gain(m.to["gain"]))
        return true
    }
}

final class LowCutUnit: SoundUnit {
    private let filters = Filters(4)

    override func memory(_ p: ParamValues) -> Double { 3 / max(10, p["frequency"]) + 0.02 }
    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        filters.set(m) { p in
            let steps = ["soft": 1, "steep": 4][p.text("steepness")] ?? 2
            let row = (Biquad.qs[steps] ?? []).map { Biquad.highPass(p["frequency"], q: $0) }
            return row + [Biquad](repeating: .none, count: 4 - steps)
        }
        filters.run(l, r)
        return true
    }
}

final class MuffledUnit: SoundUnit {
    private let filters = Filters(3), dry = Stereo(SoundUnit.size)
    /// Where the amount is. A jump, like the one from muffled to clear when the beat drops, takes 40 ms: it goes through eight octaves, and all of
    /// them at once would crack.
    private var amount: Double?

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size, start = amount ?? m.from["amount"], end = start + min(14, max(-14, m.to["amount"] - start))
        amount = end
        // Fully there from 3 % on; at 0 nothing is touched.
        let a = min(1, start / 3), b = min(1, end / 3)
        dry.l.copy(l, n); dry.r.copy(r, n)
        func row(_ p: ParamValues, _ i: Int) -> [Biquad] {
            let amount = end / 100, t = Double(i) / Mixer.rate
            // Two slow waves that never meet again the same way, up to an octave each way.
            let swing = (0.6 * sin(2 * .pi * 0.21 * t) + 0.4 * sin(2 * .pi * 0.57 * t + 1)) * p["wobble"] / 100
            // 22 kHz at 0, 870 Hz at 60 %, 100 Hz at 100 %.
            let f = 22_000 * pow(1.0 / 220, amount) * pow(2, swing * min(1, amount * 3))
            let edge = p["edge"] / 100
            return [.lowShelf(110, p["boom"] / 100 * 10 * min(1, amount * 3)), .lowPass(f, q: 0.5412), .lowPass(f, q: 1.3066 * pow(6, edge))]
        }
        if m.isFixed && m.from["wobble"] == 0 { filters.set(row(m.from, 0)) } else { filters.set(row(m.to, m.clock + n)) }
        filters.run(l, r)
        guard a < 1 || b < 1 else { return true }
        SoundUnit.scale(l, r, a, b)
        SoundUnit.add(dry.l, to: l, 1 - a, 1 - b)
        SoundUnit.add(dry.r, to: r, 1 - a, 1 - b)
        return true
    }
}

final class TelephoneUnit: SoundUnit {
    private let before = Filters(5, channels: 1), after = Filters(3, channels: 1), shaper = Shaper()
    private let hiss = Samples.allocate(capacity: SoundUnit.size)
    deinit { hiss.deallocate() }

    override var delay: Int { Shaper.delay }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        // One small speaker: both sides are the same.
        l.add(r, n)
        l.scale(0.5, n)
        func edges(_ p: ParamValues) -> (Double, Double) { let low = p["low"]; return (low, max(p["high"], low * 1.3)) }
        before.set(m) { p in
            let (low, high) = edges(p), nasal = p["nasal"] / 100, qs = Biquad.qs[2] ?? []
            return qs.map { .highPass(low, q: $0) } + qs.map { .lowPass(high, q: $0) } + [.peak((low * high).squareRoot() * 1.25, nasal * 13, octaves: 1.1)]
        }
        before.run([l], n)

        func drive(_ p: ParamValues) -> Double { 0.3 * pow(60, p["grit"] / 100) }
        let a = drive(m.from), b = drive(m.to)
        shaper.run(l, nil) { x, n in Bend.warm(x, n, a, b, lean: 0.15) }

        // Hiss, and now and then a crackle, both cut off by the same small speaker.
        let noise = m.from["noise"] / 100, noiseEnd = m.to["noise"] / 100
        if noise > 0 || noiseEnd > 0 {
            Noise.white(m.clock, 1, hiss)
            SoundUnit.add(hiss, to: l, 0.09 * noise * noise * m.presence.0, 0.09 * noiseEnd * noiseEnd * m.presence.1)
            if m.presence.0 > 0 { Crackle.add(l, m.clock, density: 3 + 30 * noise, gain: 0.35 * noise, stream: 2) }
        }
        after.set(m) { p in let (low, high) = edges(p); return [.highPass(low * 0.8), .lowPass(high * 1.15, q: 0.5412), .lowPass(high * 1.15, q: 1.3066)] }
        after.run([l], n)
        // What is left of the band would be too quiet next to other clips.
        l.scale(1.5, n)
        r.copy(l, n)
        return true
    }
}

/// Curves that saturate. The sound is driven from `a` to `b` times; what has a usual level stays about as loud as it was.
enum Bend {
    /// A soft S that leans to one side, like a tube.
    static func warm(_ x: Samples, _ n: Int, _ a: Double, _ b: Double, lean: Double) {
        var count = Int32(n), shift = Float(lean), back = -tanhf(shift)
        ramp(x, n, a, b)
        vDSP_vsadd(x, 1, &shift, x, 1, vDSP_Length(n))
        vvtanhf(x, x, &count)
        vDSP_vsadd(x, 1, &back, x, 1, vDSP_Length(n))
        level(x, n, a, b, slope: 1 - tanh(lean) * tanh(lean))
    }

    /// Cuts the wave off flat.
    static func hard(_ x: Samples, _ n: Int, _ a: Double, _ b: Double) {
        ramp(x, n, a, b)
        var low: Float = -1, high: Float = 1
        vDSP_vclip(x, 1, &low, &high, x, 1, vDSP_Length(n))
        level(x, n, a, b, slope: 1)
    }

    /// Folds the lower half up a little and squares it all off.
    static func fuzz(_ x: Samples, _ n: Int, _ a: Double, _ b: Double, _ spare: Samples) {
        var count = Int32(n), up: Float = 0.45
        ramp(x, n, a * 3, b * 3)
        vDSP_vabs(x, 1, spare, 1, vDSP_Length(n))
        vDSP_vsma(spare, 1, &up, x, 1, x, 1, vDSP_Length(n))
        vvtanhf(x, x, &count)
        level(x, n, a, b, slope: 3)
    }

    private static func ramp(_ x: Samples, _ n: Int, _ a: Double, _ b: Double) {
        var g = Float(a), d = Float((b - a) / Double(n))
        vDSP_vrampmul(x, 1, &g, &d, x, 1, vDSP_Length(n))
    }
    private static func level(_ x: Samples, _ n: Int, _ a: Double, _ b: Double, slope: Double) {
        func gain(_ drive: Double) -> Double { let t = tanh(0.35 * drive * slope); return 0.35 / t * (1 - 0.25 * t * t) }
        ramp(x, n, gain(a), gain(b))
    }
}

final class DistortionUnit: SoundUnit {
    private let shaper = Shaper(), after = Filters(2)
    private let dry = Past(Shaper.delay + 1), spare = Samples.allocate(capacity: SoundUnit.size * 4)
    deinit { spare.deallocate() }

    override var delay: Int { Shaper.delay }
    override func memory(_ p: ParamValues) -> Double { 0.2 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        dry.add(l, r)
        func drive(_ p: ParamValues) -> Double { 0.25 * pow(160, p["drive"] / 100) }
        let a = drive(m.from), b = drive(m.to), kind = m.from.text("kind"), spare = spare
        shaper.run(l, r) { x, n in
            switch kind {
            case "hard": Bend.hard(x, n, a, b)
            case "fuzz": Bend.fuzz(x, n, a, b, spare)
            default: Bend.warm(x, n, a, b, lean: 0.2)
            }
        }
        // The lean leaves a constant offset behind that nobody hears but that eats headroom.
        after.set(m) { [.highPass(12), .lowPass($0["tone"])] }
        after.run(l, r)
        blend(l, r, dry, Shaper.delay, m)
        SoundUnit.scale(l, r, SoundUnit.gain(m.from["gain"]), SoundUnit.gain(m.to["gain"]))
        return true
    }
}

/// Mixes the untouched sound back in, by the setting "blend".
private func blend(_ l: Samples, _ r: Samples, _ dry: Past, _ delay: Int, _ m: SoundUnit.Moment) {
    let a = m.from["blend"] / 100, b = m.to["blend"] / 100
    if a == 1 && b == 1 { return }
    SoundUnit.scale(l, r, a, b)
    SoundUnit.add(dry.l - delay, to: l, 1 - a, 1 - b)
    SoundUnit.add(dry.r - delay, to: r, 1 - a, 1 - b)
}

final class CrusherUnit: SoundUnit {
    private let filters = Filters(2), dry = Past(1), scale = Samples.allocate(capacity: SoundUnit.size)
    private var held: (Float, Float) = (0, 0)
    /// The loudest of each block of the last half second. The steps of level are parts of the loudest of these: a quiet voice would otherwise lie
    /// below the first one and be gone. (What is far below everything still goes, like the noise between words.)
    private var peaks = [Float](repeating: 0, count: 96), top = CrusherUnit.least
    private static let least: Float = 0.06
    deinit { scale.deallocate() }

    override func memory(_ p: ParamValues) -> Double { 0.53 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        dry.add(l, r)
        // How many samples the coarse rate has taken so far tells when to take the next.
        let (a, b) = m.turns("rate"), from = a - a.rounded(.down), step = (b - a) / Double(n)
        if step < 0.999 {
            var last = 0
            for i in 0..<n {
                let k = Int(from + Double(i) * step)
                if k > last || (i == 0 && from < step) { last = k; held = (l[i], r[i]) }
                l[i] = held.0; r[i] = held.1
            }
        }
        // Steps of level, with silence as one of them.
        let k = m.clock / n % peaks.count
        peaks[k < 0 ? k + peaks.count : k] = max(vDSP.maximumMagnitude(UnsafeBufferPointer(start: l, count: n)), vDSP.maximumMagnitude(UnsafeBufferPointer(start: r, count: n)))
        let loud = max(CrusherUnit.least, vDSP.maximum(peaks)), parts = Float(pow(2, m.to["bits"] - 1))
        var first = top / parts, last = loud / parts, half: Float = 0.5, count = Int32(n)
        top = loud
        vDSP_vgen(&first, &last, scale, 1, vDSP_Length(n))
        for x in [l, r] {
            vDSP_vdiv(scale, 1, x, 1, x, 1, vDSP_Length(n))
            vDSP_vsadd(x, 1, &half, x, 1, vDSP_Length(n))
            vvfloorf(x, x, &count)
            vDSP_vmul(x, 1, scale, 1, x, 1, vDSP_Length(n))
        }
        filters.set(m) { p in p.bool("smooth") ? Biquad.qs[2, default: []].map { .lowPass(p["rate"] * 0.42, q: $0) } : [.none, .none] }
        filters.run(l, r)
        blend(l, r, dry, 0, m)
        return true
    }
}

final class WidthUnit: SoundUnit {
    private let filters = Filters(1)
    private let side = Stereo(SoundUnit.size), chain = [353, 571, 829].map { AllPass($0, 0.6) }

    override func memory(_ p: ParamValues) -> Double { 0.15 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size, s = side.l, wide = side.r
        // l becomes the middle, s the sides.
        s.copy(l, n)
        s.add(r, n, gain: -1)
        s.scale(0.5, n)
        l.add(r, n)
        l.scale(0.5, n)
        wide.copy(l, n)
        for a in chain { a.run(wide, n) }
        filters.setEach(m) { p in let f = p["monoBelow"]; return [[f > 0 ? .highPass(f) : .none, .highPass(max(f, 150))]] }
        filters.run(s, wide)
        var g = Float(m.from["width"] / 100), d = Float((m.to["width"] - m.from["width"]) / 100 / Double(n))
        vDSP_vrampmul(s, 1, &g, &d, s, 1, vDSP_Length(n))
        // The middle, smeared in time, to one side with a plus and to the other with a minus: in mono it cancels out.
        SoundUnit.add(wide, to: s, m.from["spread"] / 100 * 0.8, m.to["spread"] / 100 * 0.8)
        r.copy(l, n)
        l.add(s, n)
        r.add(s, n, gain: -1)
        return true
    }
}

/// Smears a sound in time without changing how loud each frequency is.
final class AllPass {
    private let line: Samples, size: Int, gain: Float
    private var at = 0

    init(_ size: Int, _ gain: Float) { self.size = size; self.gain = gain; line = .allocate(capacity: size); line.clear(size) }
    deinit { line.deallocate() }

    func run(_ x: Samples, _ count: Int) {
        var done = 0, g = gain, minus = -gain
        withUnsafeTemporaryAllocation(of: Float.self, capacity: size) { b in
            guard let old = b.baseAddress else { return }
            while done < count {
                let n = min(count - done, size - at), y = x + done, w = line + at, c = vDSP_Length(n)
                old.copy(w, n)
                vDSP_vsma(old, 1, &g, y, 1, w, 1, c)       // w = x + g * old
                vDSP_vsma(w, 1, &minus, old, 1, y, 1, c)   // y = old - g * w
                at = (at + n) % size
                done += n
            }
        }
    }
}
