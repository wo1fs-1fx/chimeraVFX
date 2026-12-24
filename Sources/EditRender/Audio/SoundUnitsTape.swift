import Accelerate
import EditCore
import Foundation

// Sound effects that play a sound from another machine: tape, records, a robot's throat.

/// Reads a sound a little earlier or later than it is, by a curve: the pitch wavers.
final class Wobble {
    /// Samples it comes late on average, and how far it can go from there.
    static let delay = 1024, reach = 900.0
    private let line = Past(2 * delay + 64), table = SincTable.table(for: 1, exact: true)
    private let row = Samples.allocate(capacity: 64)
    deinit { row.deallocate() }

    /// `place` says how many samples ahead of its place the sound is at a time in seconds.
    func run(_ l: Samples, _ r: Samples, _ m: SoundUnit.Moment, isStill: Bool, _ place: (Double, ParamValues) -> Double) {
        let n = SoundUnit.size, width = Double(n)
        line.add(l, r)
        if isStill { l.copy(line.l - Wobble.delay, n); r.copy(line.r - Wobble.delay, n); return }
        let t0 = Double(m.clock) / Mixer.rate, t1 = Double(m.clock + n) / Mixer.rate, d = 1 / Mixer.rate
        let p0 = place(t0, m.from), p1 = place(t1, m.to)
        // A curve with the right slope at both ends, so that the pitch glides on from block to block.
        let s0 = (place(t0 + d, m.from) - place(t0 - d, m.from)) / 2 * width, s1 = (place(t1 + d, m.to) - place(t1 - d, m.to)) / 2 * width
        let a = 2 * p0 - 2 * p1 + s0 + s1, b = -3 * p0 + 3 * p1 - 2 * s0 - s1
        for i in 0..<n {
            let u = Double(i) / width, shift = ((a * u + b) * u + s0) * u + p0
            table.pick(line.l, line.r, at: Double(i - Wobble.delay) + min(Wobble.reach, max(-Wobble.reach, shift)), row, l + i, r + i)
        }
    }

    /// A swing of a frequency that changes the pitch by up to `by` percent.
    static func swing(_ t: Double, _ frequency: Double, _ by: Double, _ start: Double = 0) -> Double {
        by / 100 / (2 * .pi * frequency) * Mixer.rate * sin(2 * .pi * (frequency * t + start))
    }
}

/// Clicks of dust and scratches.
enum Crackle {
    /// The longest click, in samples.
    private static let longest = 1200

    /// Adds clicks: about `density` in a second, mostly quiet ones. They depend only on the position.
    static func add(_ x: Samples, _ at: Int, density: Double, gain: Double, stream: Int, body: Double = 1) {
        let n = SoundUnit.size, slot = 256
        guard density > 0, gain > 0 else { return }
        for k in (at - longest).floored(by: slot)...(at + n - 1).floored(by: slot) {
            for j in 0..<4 where Noise.value(k * 4 + j, stream) < density * Double(slot) / Mixer.rate / 4 {
                func random(_ i: Int) -> Double { Noise.value(k * 4 + j, stream + 100 * i) }
                let start = k * slot + Int(random(1) * Double(slot)), loud = gain * (0.06 + pow(random(2), 5))
                // One or two swings that die away: short and high for dust, longer and lower for a scratch.
                let pitch = 0.12 * pow(9, random(4)) / body, ring = (0.8 + 2.4 * random(3) * random(3)) / pitch
                let sign = random(5) < 0.5 ? -1.0 : 1.0
                for i in max(0, at - start)..<max(0, at - start, min(Crackle.longest, Int(ring * 7), at + n - start)) {
                    let t = Double(i)
                    x[start + i - at] += Float(loud * sign * exp(-t / ring) * cos(pitch * t) * min(1, (t + 1) / 3))
                }
            }
        }
    }
}

final class TapeUnit: SoundUnit {
    private let wobble = Wobble(), tone = Filters(3), hiss = Filters(2), noise = Stereo(SoundUnit.size)

    override var delay: Int { Wobble.delay }
    override func memory(_ p: ParamValues) -> Double { 0.25 }

    /// Damaged spots: one out of a few half seconds has one.
    private func dropout(_ t: Double, _ amount: Double) -> Double {
        guard amount > 0 else { return 1 }
        var g = 1.0
        for i in Int((t * 2).rounded(.down)) - 1...Int((t * 2).rounded(.down)) + 1 where Noise.value(i, 31) < amount * 0.55 {
            let at = (Double(i) + Noise.value(i, 32)) / 2, width = 0.025 + 0.09 * Noise.value(i, 33), x = abs(t - at) / width
            if x < 1 { g *= 1 - (0.35 + 0.6 * Noise.value(i, 34)) * min(1, 0.4 + amount) * (1 - x * x) * (1 - x * x) }
        }
        return g
    }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        func isStill(_ p: ParamValues) -> Bool { p["wow"] == 0 && p["flutter"] == 0 }
        wobble.run(l, r, m, isStill: isStill(m.from) && isStill(m.to)) { t, p in
            let wow = p["wow"] / 100, flutter = p["flutter"] / 100
            var x = 0.0
            if wow > 0 { x += wow * (Wobble.swing(t, 0.55, 1.3) + Wobble.swing(t, 0.23, 0.7, 0.2) + 90 * Noise.drift(t * 1.1, 21)) }
            if flutter > 0 { x += flutter * (Wobble.swing(t, 6.3, 0.8) + Wobble.swing(t, 9.7, 0.6, 0.4) + 2.5 * Noise.drift(t * 17, 22)) }
            return x
        }
        let age = m.from["age"] / 100, ageEnd = m.to["age"] / 100
        for x in [l, r] { Bend.warm(x, n, 0.25 + 1.6 * age, 0.25 + 1.6 * ageEnd, lean: 0.08) }
        let a = m.from["hiss"] / 100, b = m.to["hiss"] / 100
        if a > 0 || b > 0 {
            Noise.white(m.clock, 11, noise.l); Noise.white(m.clock, 12, noise.r)
            hiss.set([.highPass(700), .highShelf(5000, 4)])
            hiss.run(noise.l, noise.r)
            for (x, y) in [(noise.l, l), (noise.r, r)] { SoundUnit.add(x, to: y, 0.03 * a * a * m.presence.0, 0.03 * b * b * m.presence.1) }
        }
        tone.set(m) { p in
            let age = p["age"] / 100
            return [.highPass(20 + 30 * age), .peak(95, 3.5 * age, octaves: 1.2), .lowPass(20_000 * pow(0.22, age))]
        }
        tone.run(l, r)
        let t = Double(m.clock) / Mixer.rate, d = Double(n) / Mixer.rate
        SoundUnit.scale(l, r, dropout(t, m.from["dropouts"] / 100), dropout(t + d, m.to["dropouts"] / 100))
        return true
    }
}

final class VinylUnit: SoundUnit {
    private let wobble = Wobble(), tone = Filters(5), surface = Filters(2), motor = Filters(2)
    private let noise = Stereo(SoundUnit.size), rumble = Stereo(SoundUnit.size), dust = Stereo(SoundUnit.size)
    /// Turns per second of a long-playing record.
    private static let speed = 33.333 / 60

    override var delay: Int { Wobble.delay }
    override func memory(_ p: ParamValues) -> Double { 0.25 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        wobble.run(l, r, m, isStill: m.from["warp"] == 0 && m.to["warp"] == 0) { t, p in
            p["warp"] / 100 * (Wobble.swing(t, VinylUnit.speed, 0.9) + Wobble.swing(t, 2 * VinylUnit.speed, 0.25, 0.3) + 12 * Noise.drift(t * 1.7, 41))
        }
        let warmth = m.from["warmth"] / 100, warmthEnd = m.to["warmth"] / 100
        for x in [l, r] { Bend.warm(x, n, 0.25 + 0.9 * warmth, 0.25 + 0.9 * warmthEnd, lean: 0.12) }

        let old = m.from["age"] / 100, age = m.to["age"] / 100, a = m.from["noise"] / 100, b = m.to["noise"] / 100
        if a > 0 || b > 0 {
            Noise.white(m.clock, 51, noise.l); Noise.white(m.clock, 52, noise.r)
            rumble.l.copy(noise.l, n); rumble.r.copy(noise.r, n)
            surface.set([.highPass(250), .tilt(1500, gain: 0.35)])
            surface.run(noise.l, noise.r)
            motor.set([.highPass(18), .lowPass(42)])
            motor.run(rumble.l, rumble.r)
            for (x, y, out) in [(noise.l, rumble.l, l), (noise.r, rumble.r, r)] {
                SoundUnit.add(x, to: out, 0.028 * a * a * (1 + old) * m.presence.0, 0.028 * b * b * (1 + age) * m.presence.1)
                SoundUnit.add(y, to: out, 0.25 * a * a * m.presence.0, 0.25 * b * b * m.presence.1)
            }
        }
        let crackle = m.to["crackle"] / 100
        if crackle > 0, m.presence.0 > 0 {
            // Dust sits on one wall of the groove or the other, scratches are heard on both sides.
            dust.clear()
            Crackle.add(dust.l, m.clock, density: 28 * crackle, gain: 0.22 * crackle, stream: 61)
            Crackle.add(dust.r, m.clock, density: 28 * crackle, gain: 0.22 * crackle, stream: 62)
            rumble.clear()
            Crackle.add(rumble.l, m.clock, density: 2.4 * crackle, gain: 0.42 * crackle, stream: 63, body: 2.5)
            for (x, out) in [(dust.l, l), (dust.r, r), (rumble.l, l), (rumble.l, r)] { SoundUnit.add(x, to: out, m.presence.0, m.presence.1) }
        }

        tone.set(m) { p in
            let w = p["warmth"] / 100, old = p["age"] / 100
            return [.highPass(16 * pow(22, old)), .peak(180, 2.5 * w * (1 - old), octaves: 1.4), .peak(1300, 9 * old, octaves: 1.4),
                    .highShelf(7500, -7 * w * (1 - old)), .lowPass(20_000 * pow(0.16, old), q: 0.8)]
        }
        tone.run(l, r)
        // Old records have one channel.
        if old > 0 || age > 0 {
            let cross = min(1, old * 1.5) / 2, crossEnd = min(1, age * 1.5) / 2
            dust.l.copy(l, n); dust.r.copy(r, n)
            SoundUnit.scale(l, r, 1 - cross, 1 - crossEnd)
            SoundUnit.add(dust.r, to: l, cross, crossEnd)
            SoundUnit.add(dust.l, to: r, cross, crossEnd)
        }
        return true
    }
}

/// A voice on one note: its spectrum, 21 ms at a time, is laid down as pulses at that pitch. What was between the pulses, the melody of
/// speech, is gone; the vowels stay.
final class RobotUnit: SoundUnit {
    private static let frame = 1024, half = 512
    private let line = Past(2 * frame), sum = Stereo(frame + 2 * SoundUnit.size), dry = Past(frame)
    private let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
    private let window = Samples.allocate(capacity: frame), wave = Samples.allocate(capacity: frame), size = Samples.allocate(capacity: half)
    private let phase = Samples.allocate(capacity: half), re = Samples.allocate(capacity: half), im = Samples.allocate(capacity: half)
    /// The hollow body: two pipes that ring.
    private let pipes = Past(512)
    private let x = Samples.allocate(capacity: SoundUnit.size)

    override init() { vDSP_hann_window(window, vDSP_Length(RobotUnit.frame), Int32(vDSP_HANN_DENORM)) }
    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
        for p in [window, wave, size, phase, re, im, x] { p.deallocate() }
    }

    override var delay: Int { RobotUnit.frame }
    override func memory(_ p: ParamValues) -> Double { 0.25 }
    override func tail(_ p: ParamValues) -> Double { 0.1 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        let n = SoundUnit.size
        dry.add(l, r)
        // A voice is in the middle.
        x.copy(l, n)
        x.add(r, n)
        x.scale(0.5, n)
        line.add(x, x)
        let (from, to) = m.turns("note"), step = (to - from) / Double(n)
        var turn = from.rounded(.up)
        while turn < to, step > 0 {
            pulse(at: (turn - from) / step, apart: 1 / step)
            turn += 1
        }
        x.copy(sum.l, n)
        sum.drop(n)

        let metal = m.from["metal"] / 100, metalEnd = m.to["metal"] / 100
        pipes.step()
        for (p, back) in [(pipes.l, 347), (pipes.r, 461)] {
            p.copy(x, n)
            SoundUnit.add(p - back, to: p, 0.82 * min(1, metal * 1.6), 0.82 * min(1, metalEnd * 1.6))
        }
        var gain = Float(1 - 0.6 * metal), step2 = Float(-0.6 * (metalEnd - metal) / Double(n))
        vDSP_vrampmul(x, 1, &gain, &step2, x, 1, vDSP_Length(n))
        SoundUnit.add(pipes.l, to: x, 0.45 * metal, 0.45 * metalEnd)
        SoundUnit.add(pipes.r, to: x, -0.4 * metal, -0.4 * metalEnd)

        let a = min(1, m.from["buzz"] / 5), b = min(1, m.to["buzz"] / 5)
        if a > 0 || b > 0 {
            let (s, e) = m.turns("buzz")
            for i in 0..<n {
                let u = Double(i) / Double(n), t = s + (e - s) * u, k = a + (b - a) * u
                x[i] *= Float(1 - k + k * 1.35 * sin(2 * .pi * (t - t.rounded(.down))))
            }
        }
        let c = m.from["amount"] / 100, d = m.to["amount"] / 100
        for (out, own) in [(l, dry.l), (r, dry.r)] {
            out.clear(n)
            SoundUnit.add(own - RobotUnit.frame, to: out, 1 - c, 1 - d)
            SoundUnit.add(x, to: out, c, d)
        }
        return true
    }

    /// Lays down a pulse `at` samples after the start of the block (and its middle half a frame later).
    private func pulse(at: Double, apart: Double) {
        guard let setup else { return }
        let whole = Int(at), n = vDSP_Length(RobotUnit.half), size4 = vDSP_Length(RobotUnit.frame)
        var count = Int32(RobotUnit.half), split = DSPSplitComplex(realp: re, imagp: im)
        // The frame around the sample half a frame back from there.
        vDSP_vmul(line.l + whole - RobotUnit.frame, 1, window, 1, wave, 1, size4)
        var power: Float = 0, made: Float = 0
        vDSP_measqv(line.l + whole - RobotUnit.frame, 1, &power, size4)
        guard power > 1e-12 else { return }
        wave.withMemoryRebound(to: DSPComplex.self, capacity: RobotUnit.half) { vDSP_ctoz($0, 2, &split, 1, n) }
        vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
        re[0] = 0; im[0] = 0
        vDSP_zvabs(&split, 1, size, 1, n)
        // No phases, but for the shift to the middle of the frame and the part of a sample.
        var start: Float = 0, turn = Float(-2 * Double.pi / Double(RobotUnit.frame) * (Double(RobotUnit.half) + at - Double(whole)))
        vDSP_vramp(&start, &turn, phase, 1, n)
        vvsincosf(im, re, phase, &count)
        re.multiply(size, RobotUnit.half)
        im.multiply(size, RobotUnit.half)
        vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_INVERSE))
        wave.withMemoryRebound(to: DSPComplex.self, capacity: RobotUnit.half) { vDSP_ztoc(&split, 1, $0, 2, n) }
        wave.multiply(window, RobotUnit.frame)
        vDSP_svesq(wave, 1, &made, size4)
        // As loud as the voice is there.
        guard made > 0 else { return }
        (sum.l + whole).add(wave, RobotUnit.frame, gain: (power * Float(apart) / made).squareRoot())
    }
}
