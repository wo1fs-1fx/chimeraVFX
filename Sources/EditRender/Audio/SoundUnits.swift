import Accelerate
import EditCore
import Foundation

// SOUND EFFECTS
//
// An effect of kind .audio (EditEffects/Library/SoundEffects.swift) has no shader. Its id picks the class that does the work:
//
//   equalizer     EqualizerUnit    two shelves with a peak between them
//   lowCut        LowCutUnit       Butterworth high-pass, 12 to 48 dB per octave
//   muffled       MuffledUnit      low-pass, 24 dB per octave, with a resonance, a bass shelf and a slow swing
//   telephone     TelephoneUnit    band-pass, a resonance, saturation, line noise
//   distortion    DistortionUnit   waveshaping at four times the sample rate
//   bitCrusher    CrusherUnit      sample and hold, fewer steps of level
//   stereoWidth   WidthUnit        middle and sides, the sides' lows cut, an all-pass chain for mono
//   compressor    CompressorUnit   gain from the level around each moment
//   voiceBoost    VoiceUnit        equalizer, leveler, compressor, de-esser
//   voiceIsolation IsolationUnit   the voice isolation of macOS, see Isolation.swift
//   noiseGate     GateUnit
//   ducking       DuckingUnit      gain from the level of other clips
//   reverb        ReverbUnit       feedback delay network of 16 lines
//   echo          EchoUnit         delay with filtered feedback
//   chorus        ChorusUnit       three wavering delays a side
//   pan8D         OrbitUnit        delays and shadows of a head, and a room
//   robot         RobotUnit        spectra without phases, laid down at one pitch
//   tapeWobble    TapeUnit         wavering delay, saturation, hiss, dropouts
//   vinyl         VinylUnit        wavering delay, crackle, rumble
//   pitch         PitchReader      no unit: it reads ahead, see Pitch.swift. The reverb's pitch drop uses it too
//
// A unit gets 256 samples (5 ms) at a time and changes them in place. `Moment` has the settings at the first of them and just
// after the last; whatever depends on them has to glide in between. Blocks lie on a fixed grid, and before a unit starts in the
// middle of a clip it runs through `memory` seconds of what came before, so the result is the same wherever playing starts.
// Anything random has to come from the position (`Noise`), anything that swings from `Moment.turns`.
//
// To add one: its definition in SoundEffects.swift, a subclass of SoundUnit, a line in `SoundUnits.make`.

/// An effect at work on one clip.
class SoundUnit {
    static let size = MixSession.step

    /// The settings over 256 samples, and where these lie.
    struct Moment {
        /// At the first sample and just after the last one.
        let from: ParamValues, to: ParamValues
        /// Nothing moves the settings, now or later.
        let isFixed: Bool
        /// The composition's sample the first one belongs to.
        let time: Int
        /// The same counted from the start of the source, for things that go on over cuts.
        let clock: Int
        /// 1 while the clip plays and 0 outside, at both ends: noise that is added must not go on when the clip is over.
        let presence: (Double, Double)
        /// For a setting in turns per second: the turns made so far, at both ends.
        let turns: (_ id: String) -> (Double, Double)

        /// Turns made at a steady speed.
        func turns(at speed: Double) -> (Double, Double) {
            (Double(clock) / Mixer.rate * speed, Double(clock + SoundUnit.size) / Mixer.rate * speed)
        }
    }

    /// Samples its output comes later than its input.
    var delay: Int { 0 }
    /// Seconds it needs to settle when it starts in the middle of a clip.
    func memory(_ p: ParamValues) -> Double { 0.05 }
    /// Seconds it goes on after the sound has ended.
    func tail(_ p: ParamValues) -> Double { 0 }
    /// Called once, for effects that listen to other clips.
    func meet(_ voice: Voice, _ p: ParamValues, in plan: SoundPlan, _ pool: SourcePool, waits: Bool) {}
    /// Changes 256 samples in place. False when it needed something that isn't decoded yet.
    func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool { true }

    static func gain(_ decibels: Double) -> Double { pow(10, decibels / 20) }

    /// Multiplies both sides by a gain that goes from one value to another.
    static func scale(_ l: Samples, _ r: Samples, _ from: Double, _ to: Double, _ n: Int = SoundUnit.size) {
        if from == 1 && to == 1 { return }
        if from == to { l.scale(Float(from), n); r.scale(Float(from), n); return }
        var g = Float(from), d = Float((to - from) / Double(n))
        vDSP_vrampmul2(l, r, 1, &g, &d, l, r, 1, vDSP_Length(n))
    }

    /// Adds a row to another at a gain that goes from one value to another.
    static func add(_ x: UnsafePointer<Float>, to y: Samples, _ from: Double, _ to: Double, _ n: Int = SoundUnit.size) {
        if from == 0 && to == 0 { return }
        if from == to { y.add(x, n, gain: Float(from)); return }
        var g = Float(from), d = Float((to - from) / Double(n))
        vDSP_vrampmuladd(x, 1, &g, &d, y, 1, vDSP_Length(n))
    }
}

enum SoundUnits {
    static func make(_ e: Effect) -> SoundUnit? {
        switch e.type {
        case "equalizer": return EqualizerUnit()
        case "lowCut": return LowCutUnit()
        case "muffled": return MuffledUnit()
        case "telephone": return TelephoneUnit()
        case "distortion": return DistortionUnit()
        case "bitCrusher": return CrusherUnit()
        case "stereoWidth": return WidthUnit()
        case "compressor": return CompressorUnit()
        case "voiceBoost": return VoiceUnit()
        case "voiceIsolation": return IsolationUnit()
        case "noiseGate": return GateUnit()
        case "ducking": return DuckingUnit()
        case "reverb": return ReverbUnit()
        case "echo": return EchoUnit()
        case "chorus": return ChorusUnit()
        case "pan8D": return OrbitUnit()
        case "robot": return RobotUnit()
        case "tapeWobble": return TapeUnit()
        case "vinyl": return VinylUnit()
        default: return nil
        }
    }
}

// MARK: Tools

/// A second-order filter: y = b0 x + b1 x' + b2 x'' - a1 y' - a2 y''. Shapes after Robert Bristow-Johnson's cookbook.
struct Biquad: Equatable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    static let none = Biquad()

    private init() {}
    private init(_ b0: Double, _ b1: Double, _ b2: Double, over a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0; self.a1 = a1 / a0; self.a2 = a2 / a0
    }
    private static func angle(_ f: Double) -> (cos: Double, sin: Double, w: Double) {
        let w = 2 * Double.pi * f.clamped(4, 23_000) / Mixer.rate
        return (cos(w), sin(w), w)
    }

    static func lowPass(_ f: Double, q: Double = 0.7071) -> Biquad {
        let (c, s, _) = angle(f), a = s / (2 * q)
        return Biquad((1 - c) / 2, 1 - c, (1 - c) / 2, over: 1 + a, -2 * c, 1 - a)
    }
    static func highPass(_ f: Double, q: Double = 0.7071) -> Biquad {
        let (c, s, _) = angle(f), a = s / (2 * q)
        return Biquad((1 + c) / 2, -1 - c, (1 + c) / 2, over: 1 + a, -2 * c, 1 - a)
    }
    /// Louder or quieter around a frequency.
    static func peak(_ f: Double, _ decibels: Double, octaves: Double) -> Biquad {
        if decibels == 0 { return none }
        let (c, s, w) = angle(f), g = pow(10, decibels / 40), a = s * sinh(0.3466 * octaves * w / s)
        return Biquad(1 + a * g, -2 * c, 1 - a * g, over: 1 + a / g, -2 * c, 1 - a / g)
    }
    /// Louder or quieter below a frequency.
    static func lowShelf(_ f: Double, _ decibels: Double) -> Biquad {
        if decibels == 0 { return none }
        let (c, s, _) = angle(f), g = pow(10, decibels / 40), a = s * 0.7071, k = 2 * g.squareRoot() * a
        let up = g + 1, down = g - 1
        return Biquad(g * (up - down * c + k), 2 * g * (down - up * c), g * (up - down * c - k), over: up + down * c + k, -2 * (down + up * c), up + down * c - k)
    }
    /// Louder or quieter above a frequency.
    static func highShelf(_ f: Double, _ decibels: Double) -> Biquad {
        if decibels == 0 { return none }
        let (c, s, _) = angle(f), g = pow(10, decibels / 40), a = s * 0.7071, k = 2 * g.squareRoot() * a
        let up = g + 1, down = g - 1
        return Biquad(g * (up + down * c + k), -2 * g * (down + up * c), g * (up + down * c - k), over: up - down * c + k, 2 * (down - up * c), up - down * c - k)
    }
    /// A soft slope from 1 at the bottom to `gain` at the top, half way at `f`.
    static func tilt(_ f: Double, gain: Double) -> Biquad {
        let k = tan(angle(f).w / 2)
        return Biquad(gain + k, k - gain, 0, over: 1 + k, k - 1, 0)
    }

    /// The Qs of Butterworth filters of order 2, 4 and 8.
    static let qs = [1: [0.7071], 2: [0.5412, 1.3066], 4: [0.5098, 0.6013, 0.9, 2.5629]]
}

/// Filters in a row, for several channels at once. New settings glide in over a block, so that sweeps don't crackle.
/// In double precision: with 24 bits, filters for low frequencies would hiss at -80 dB.
final class Filters {
    /// Settings change this many samples at a time while they glide.
    private static let piece = 16
    private static let row = SoundUnit.size + 2

    private let sections: Int, channels: Int
    /// Five numbers for each filter of each channel: where the next block begins and where it ends.
    private var now: [Double] = [], next: [Double] = []
    /// For each channel a row with what goes in and one with what comes out of every filter, each after the last two samples of the
    /// block before. Filters that only remember what really went in and out stay quiet when their settings change.
    private let lines: UnsafeMutablePointer<Double>
    /// Does the same twice as fast for settings that never change. (It can't glide: with double precision, vDSP jumps to new settings.)
    private var steady: vDSP_biquadm_SetupD?

    init(_ sections: Int, channels: Int = 2) {
        self.sections = sections; self.channels = channels
        lines = .allocate(capacity: channels * (sections + 1) * Filters.row)
        lines.initialize(repeating: 0, count: channels * (sections + 1) * Filters.row)
    }
    deinit {
        lines.deallocate()
        if let steady { vDSP_biquadm_DestroySetupD(steady) }
    }

    /// The same filters for every channel.
    func set(_ row: [Biquad]) { set(row.map { [Biquad](repeating: $0, count: channels) }) }

    /// Filter by filter, one for each channel.
    func set(_ rows: [[Biquad]]) {
        var flat: [Double] = []
        flat.reserveCapacity(sections * channels * 5)
        for row in rows { for b in row { flat.append(b.b0); flat.append(b.b1); flat.append(b.b2); flat.append(b.a1); flat.append(b.a2) } }
        guard flat.count == sections * channels * 5 else { return }
        if now.isEmpty { now = flat }
        next = flat
    }

    /// Follows the settings of an effect.
    func set(_ m: SoundUnit.Moment, _ make: (ParamValues) -> [Biquad]) {
        setEach(m) { p in make(p).map { [Biquad](repeating: $0, count: channels) } }
    }
    func setEach(_ m: SoundUnit.Moment, _ make: (ParamValues) -> [[Biquad]]) {
        if now.isEmpty {
            set(make(m.from))
            if m.isFixed { steady = vDSP_biquadm_CreateSetupD(now, vDSP_Length(sections), vDSP_Length(channels)) }
        }
        if !m.isFixed { set(make(m.to)) }
    }

    func run(_ l: Samples, _ r: Samples) { run([l, r], SoundUnit.size) }
    /// At most 256 samples.
    func run(_ rows: [Samples], _ n: Int) {
        guard !now.isEmpty else { return }
        for (i, x) in rows.enumerated() { vDSP_vspdp(x, 1, line(i, 0) + 2, 1, vDSP_Length(n)) }
        if let steady {
            var into = (0..<channels).map { UnsafePointer(line($0, 0) + 2) }, out = (0..<channels).map { line($0, sections) + 2 }
            vDSP_biquadmD(steady, &into, 1, &out, 1, vDSP_Length(n))
        } else if now == next { filter(now, 0, n) } else {
            var between = now
            for at in stride(from: 0, to: n, by: Filters.piece) {
                let m = min(Filters.piece, n - at)
                var k = Double(at + m) / Double(n)
                vDSP_vintbD(now, 1, next, 1, &k, &between, 1, vDSP_Length(now.count))
                filter(between, at, m)
            }
            now = next
        }
        for (i, x) in rows.enumerated() { vDSP_vdpsp(line(i, sections) + 2, 1, x, 1, vDSP_Length(n)) }
        for i in 0..<(channels * (sections + 1)) { let x = lines + i * Filters.row; x[0] = x[n]; x[1] = x[n + 1] }
    }

    private func line(_ channel: Int, _ i: Int) -> UnsafeMutablePointer<Double> { lines + (channel * (sections + 1) + i) * Filters.row }

    private func filter(_ settings: [Double], _ at: Int, _ n: Int) {
        settings.withUnsafeBufferPointer { s in
            guard let s = s.baseAddress else { return }
            for i in 0..<sections { for c in 0..<channels { vDSP_deq22D(line(c, i) + at, 1, s + (i * channels + c) * 5, line(c, i + 1) + at, 1, vDSP_Length(n)) } }
        }
    }
}

/// One filter for each of many lines, worked out side by side in single precision, which is enough above some hundred Hz.
final class LineFilters {
    private let setup: vDSP_biquadm_Setup?
    private let count: Int
    private var isSet = false

    init(_ count: Int) {
        self.count = count
        setup = vDSP_biquadm_CreateSetup([[Double]](repeating: [1, 0, 0, 0, 0], count: count).flatMap { $0 }, 1, vDSP_Length(count))
    }
    deinit { if let setup { vDSP_biquadm_DestroySetup(setup) } }

    /// New settings glide in: each sample they come 2 % closer.
    func set(_ row: [Biquad]) {
        guard let setup, row.count == count else { return }
        let flat = row.flatMap { [$0.b0, $0.b1, $0.b2, $0.a1, $0.a2] }
        if isSet { vDSP_biquadm_SetTargetsDouble(setup, flat, 0.98, 1e-7, 0, 0, 1, vDSP_Length(count)) }
        else { vDSP_biquadm_SetCoefficientsDouble(setup, flat, 0, 0, 1, vDSP_Length(count)) }
        isSet = true
    }

    /// `n` samples of each line, one after the other, in place.
    func run(_ x: Samples, _ n: Int) {
        guard let setup else { return }
        var into = (0..<count).map { UnsafePointer(x + $0 * n) }, out = (0..<count).map { x + $0 * n }
        vDSP_biquadm(setup, &into, 1, &out, 1, vDSP_Length(n))
    }
}

/// The last `reach` samples of something, and the newest block behind them.
final class Past {
    private let sound: Stereo
    private let reach: Int
    private var at: Int

    init(_ reach: Int) {
        self.reach = reach
        at = reach
        sound = Stereo(reach + max(reach, 8192) + SoundUnit.size)
    }

    /// The first sample of the newest block. What came before lies in front of it.
    var l: Samples { sound.l + at }
    var r: Samples { sound.r + at }

    func add(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int = SoundUnit.size) {
        step(n)
        self.l.copy(l, n)
        self.r.copy(r, n)
    }

    /// Makes room for a block that is written by whoever asked.
    func step(_ n: Int = SoundUnit.size) {
        at += filled
        filled = n
        guard at + n > sound.count else { return }
        for p in [sound.l, sound.r] { memmove(p, p + at - reach, reach * MemoryLayout<Float>.stride) }
        at = reach
    }
    private var filled = 0
}

/// Reads `n` samples from a line that lie `from` to `to` samples back (it glides between the two). `x` is where sample 0 would be without a delay.
/// A delay that stays has to be a whole number to be exact.
func readBack(_ x: UnsafePointer<Float>, _ from: Double, _ to: Double, _ out: Samples, _ n: Int = SoundUnit.size) {
    if from == to, from == from.rounded() { out.copy(x - Int(from), n); return }
    let base = Int(min(-from, Double(n) - to - 1).rounded(.down)) - 2
    var start = Float(-from - Double(base)), step = Float(1 - (to - from) / Double(n))
    withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { b in
        guard let at = b.baseAddress else { return }
        vDSP_vramp(&start, &step, at, 1, vDSP_Length(n))
        vDSP_vqint(x + base, at, 1, out, 1, vDSP_Length(n), vDSP_Length(n + 8))
    }
}

/// A place some samples back where a line is read. It slides to a new one within a block, which bends the pitch as a tape does, and fades
/// over when that is too far to slide. At rest it is a whole number of samples: reading between them costs highs.
struct Tap {
    private var at: Double?

    mutating func read(_ x: UnsafePointer<Float>, _ from: Double, _ to: Double, _ out: Samples, _ n: Int = SoundUnit.size) {
        let start = at ?? (from == to ? from.rounded() : from), end = from == to ? to.rounded() : to
        at = end
        if abs(end - start) * 2 <= Double(n) { readBack(x, start, end, out, n); return }
        withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { b in
            guard let new = b.baseAddress else { return }
            readBack(x, start, start, out, n)
            readBack(x, end, end, new, n)
            var k: Float = 0, step = 1 / Float(n)
            vDSP_vsub(out, 1, new, 1, new, 1, vDSP_Length(n))
            vDSP_vrampmuladd(new, 1, &k, &step, out, 1, vDSP_Length(n))
        }
    }
}

/// Randomness that depends only on the position, so that it is the same each time.
enum Noise {
    private static let size = 1 << 16
    private static let table: [Float] = {
        var s: UInt64 = 0x9E37_79B9_7F4A_7C15
        // Even noise between -1 and 1 (xorshift).
        return (0..<(size + 4096)).map { _ in
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return Float(Int32(truncatingIfNeeded: s >> 24)) / Float(Int32.max)
        }
    }()

    /// A number from 0 to 1 for a whole number and a stream, mixed as in Sebastiano Vigna's splitmix64.
    static func value(_ i: Int, _ stream: Int) -> Double {
        var x = UInt64(bitPattern: Int64(i)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(bitPattern: Int64(stream)) &* 0xD1B5_4A32_D192_ED03
        x ^= x >> 30; x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27; x = x &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }

    /// Slow wandering between -1 and 1: one new goal for each whole `t`.
    static func drift(_ t: Double, _ stream: Int) -> Double {
        let i = Int(t.rounded(.down)), x = t - Double(i), k = x * x * (3 - 2 * x)
        return (value(i, stream) * (1 - k) + value(i + 1, stream) * k) * 2 - 1
    }

    /// White noise for the samples from a position on. Pieces of the table in an order that doesn't repeat.
    static func white(_ at: Int, _ stream: Int, _ out: Samples, _ n: Int = SoundUnit.size) {
        table.withUnsafeBufferPointer { t in
            guard let base = t.baseAddress else { return }
            var i = at
            while i < at + n {
                let piece = i.floored(by: 4096), end = min(at + n, (piece + 1) * 4096)
                let from = Int(value(piece, stream) * Double(size - 1))
                (out + (i - at)).copy(base + from + (i - piece * 4096), end - i)
                i = end
            }
        }
    }
}

/// Bends the wave, at four times the sample rate, so that new overtones above 24 kHz don't fold back down.
final class Shaper {
    static let delay = 16
    private static let factor = 4, taps = 65
    /// Low-pass at 20 kHz for the raised rate.
    private static let filter: [Float] = {
        let row = (0..<taps).map { i -> Double in
            let d = Double(i - taps / 2), x = Double.pi * d * 0.23
            return (d == 0 ? 1 : sin(x) / x) * kaiser(d / (Double(taps / 2) + 1), 7)
        }
        let sum = row.reduce(0, +)
        return row.map { Float($0 / sum) }
    }()
    /// The filter for each of the four new samples between two old ones.
    private static let rows: [[Float]] = (0..<factor).map { p in
        (0...(taps / factor)).reversed().map { k in
            let i = k * factor + p
            return i < taps ? filter[i] * Float(factor) : 0
        }
    }
    private let input: Past
    private let high: [Samples]
    private let size = SoundUnit.size

    init() {
        input = Past(64)
        high = (0..<2).map { _ in
            let p = Samples.allocate(capacity: 64 + SoundUnit.size * 4)
            p.clear(64 + SoundUnit.size * 4)
            return p
        }
    }
    deinit { for p in high { p.deallocate() } }

    /// `bend` works on `n` samples of one side in place. Without `r` there is just one.
    func run(_ l: Samples, _ r: Samples?, _ bend: (Samples, Int) -> Void) {
        let f = Shaper.factor, wide = size * f, tail = Shaper.taps - 1, width = Shaper.taps / f + 1
        input.add(l, r ?? l)
        var sides = [(input.l, high[0], l)]
        if let r { sides.append((input.r, high[1], r)) }
        for (x, h, out) in sides {
            memmove(h, h + wide, tail * MemoryLayout<Float>.stride)
            for p in 0..<f { vDSP_conv(x - width + 1, 1, Shaper.rows[p], 1, h + tail + p, f, vDSP_Length(size), vDSP_Length(width)) }
            bend(h + tail, wide)
            vDSP_desamp(h, f, Shaper.filter, out, vDSP_Length(size), vDSP_Length(Shaper.taps))
        }
    }
}
