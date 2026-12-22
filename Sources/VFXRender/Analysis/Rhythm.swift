import Accelerate
import Foundation
import VFXCore

/// How the sound of a file moves: what beats and hits are worked out from.
struct SoundShape {
    static let rate = 22_050.0
    /// Seconds between two values of `rise`, 5.8 ms.
    static let step = Double(hop) / rate
    private static let size = 1024, hop = 128
    /// Samples in a value of `attack`, about 1 ms.
    private static let grain = 22
    static let grainStep = Double(grain) / rate
    /// Seconds between two sets of `notes`.
    static let noteStep = 4.0 * 512 / rate

    /// New energy at each step: in all bands together, in the bass (kick drums), and in the middle and above (snares, claps).
    private(set) var rise: [Float] = [], bass: [Float] = [], snap: [Float] = []
    /// How fast the level goes up, in steps of 1 ms: shows where a hit begins.
    private(set) var attack: [Float] = []
    /// How strong each of the twelve notes is, over all octaves.
    private(set) var notes: [[Float]] = []
    /// Where there is anything to hear.
    private(set) var audible: ClosedRange<Double> = 0...0
    private(set) var seconds = 0.0

    init(_ item: MediaItem, project: ID) throws {
        guard let spectrum = Spectrum(SoundShape.size), let tones = Spectrum(2048) else { throw CommandError("The sound can't be analyzed.") }

        // Bands get wider upwards, as in hearing: single bins at first, then about a sixth of their frequency.
        var edges = [1]
        while let e = edges.last, e < 460 { edges.append(max(e + 1, Int(Double(e) * 1.16))) }
        let bands = edges.count - 1
        let deep = edges.firstIndex { Double($0) * SoundShape.rate / Double(SoundShape.size) > 130 } ?? 5, middle = edges.firstIndex { Double($0) * SoundShape.rate / Double(SoundShape.size) > 1200 } ?? 20

        var levels: [Float] = [], energy: [Float] = [], edge: [Float] = []
        var frames = Framer(size: SoundShape.size, hop: SoundShape.hop, lead: SoundShape.size / 2), grains = Framer(size: SoundShape.grain + 1, hop: SoundShape.grain, lead: 1)
        var slow = Framer(size: 2048, hop: 512, lead: 1024), thin = Framer(size: 64, hop: 4, lead: 32), low: [Float] = []
        let taps = SoundShape.lowpass(64, 0.11)
        let pitch: [Int] = (0..<1024).map { k in
            let f = Double(k) * SoundShape.rate / 4 / 2048
            return f < 65 || f > 2000 ? -1 : (Int((12 * log2(f / 440)).rounded()) % 12 + 12) % 12
        }

        func frame(_ p: UnsafePointer<Float>) {
            spectrum.measure(p)
            spectrum.power.withUnsafeBufferPointer { b in
                for k in 0..<bands {
                    var sum: Float = 0
                    vDSP_sve(b.baseAddress! + edges[k], 1, &sum, vDSP_Length(edges[k + 1] - edges[k]))
                    levels.append(sqrtf(sum))
                }
            }
        }
        func grain(_ p: UnsafePointer<Float>) {
            var e: Float = 0, d: Float = 0
            vDSP_svesq(p + 1, 1, &e, vDSP_Length(SoundShape.grain))
            // The steps from sample to sample: the bright part, where clicks show.
            vDSP_distancesq(p, 1, p + 1, 1, &d, vDSP_Length(SoundShape.grain))
            energy.append(e); edge.append(d)
        }
        func tone(_ p: UnsafePointer<Float>) {
            tones.measure(p)
            var n = [Float](repeating: 0, count: 12)
            for (k, i) in pitch.enumerated() where i >= 0 { n[i] += sqrtf(tones.power[k]) }
            notes.append(n)
        }
        func thinned(_ p: UnsafePointer<Float>) { var v: Float = 0; vDSP_dotpr(p, 1, taps, 1, &v, vDSP_Length(taps.count)); low.append(v) }
        func notesOf(_ last: Bool) {
            low.withUnsafeBufferPointer { slow.add($0, tone) }
            low.removeAll(keepingCapacity: true)
            if last { slow.finish(tone) }
        }

        var samples = 0
        try MediaReading.sound(item, project: project, rate: SoundShape.rate) { x in
            samples += x.count
            frames.add(x, frame)
            grains.add(x, grain)
            thin.add(x, thinned)
            notesOf(false)
            return true
        }
        frames.finish(frame); grains.finish(grain); thin.finish(thinned); notesOf(true)
        seconds = Double(samples) / SoundShape.rate
        rises(levels, bands, deep, middle)
        attacks(energy, edge)
    }

    private static func lowpass(_ n: Int, _ cut: Double) -> [Float] {
        let raw = (0..<n).map { i -> Double in
            let x = Double(i) - Double(n - 1) / 2, sinc = x == 0 ? 2 * cut : sin(2 * .pi * cut * x) / (.pi * x)
            return sinc * (0.5 - 0.5 * cos(2 * .pi * (Double(i) + 0.5) / Double(n)))
        }
        let sum = raw.reduce(0, +)
        return raw.map { Float($0 / sum) }
    }

    /// The gain of each band over three steps before, on a scale that hears quiet and loud parts alike.
    private mutating func rises(_ levels: [Float], _ bands: Int, _ deep: Int, _ middle: Int) {
        let count = levels.count / max(1, bands), back = 3
        rise = [Float](repeating: 0, count: count); bass = rise; snap = rise
        guard count > back else { return }
        var top: Float = 0
        vDSP_maxv(levels, 1, &top, vDSP_Length(levels.count))
        guard top > 1e-5 else { return }
        var scale = 300 / top, one: Float = 1, n = Int32(levels.count), l = levels
        vDSP_vsmsa(levels, 1, &scale, &one, &l, 1, vDSP_Length(l.count))
        let linear = l
        vvlog10f(&l, linear, &n)
        var before = [Float](repeating: 0, count: bands), gain = before, zero: Float = 0
        l.withUnsafeBufferPointer { p in
            guard let p = p.baseAddress else { return }
            for t in back..<count {
                let now = p + t * bands, then = p + (t - back) * bands
                // The strongest of the neighbours counts, so a voice that slides is no hit.
                before.withUnsafeMutableBufferPointer { b in
                    guard let b = b.baseAddress else { return }
                    b[0] = max(then[0], then[1]); b[bands - 1] = max(then[bands - 1], then[bands - 2])
                    vDSP_vmax(then, 1, then + 1, 1, b + 1, 1, vDSP_Length(bands - 2))
                    vDSP_vmax(then + 2, 1, b + 1, 1, b + 1, 1, vDSP_Length(bands - 2))
                }
                vDSP_vsub(before, 1, now, 1, &gain, 1, vDSP_Length(bands))
                vDSP_vthres(gain, 1, &zero, &gain, 1, vDSP_Length(bands))
                gain.withUnsafeBufferPointer { g in
                    guard let g = g.baseAddress else { return }
                    vDSP_sve(g, 1, &bass[t], vDSP_Length(deep))
                    vDSP_sve(g + middle, 1, &snap[t], vDSP_Length(bands - middle))
                    vDSP_sve(g, 1, &rise[t], vDSP_Length(bands))
                }
            }
        }
    }

    private mutating func attacks(_ energy: [Float], _ edge: [Float]) {
        attack = [Float](repeating: 0, count: energy.count)
        guard energy.count > 8 else { return }
        for e in [energy, edge] {
            var top: Float = 0, n = Int32(e.count)
            vDSP_maxv(e, 1, &top, vDSP_Length(e.count))
            guard top > 1e-9 else { continue }
            var floor = top * 1e-5, l = e
            vDSP_vsadd(e, 1, &floor, &l, 1, vDSP_Length(e.count))
            let raw = l
            vvlog10f(&l, raw, &n)
            if e.count == energy.count, audible.upperBound == 0 {
                let line = log10f(top) - 4.5
                if let a = l.firstIndex(where: { $0 > line }), let b = l.lastIndex(where: { $0 > line }) { audible = Double(a) * SoundShape.grainStep...Double(b + 1) * SoundShape.grainStep }
            }
            for i in 3..<l.count - 1 {
                let up = (l[i] + l[i + 1]) / 2 - (l[i - 1] + l[i - 2] + l[i - 3]) / 3
                if up > 0 { attack[i] += up }
            }
        }
    }

    /// Where the hit near a time begins, and how clear it is (0 when there is none).
    func hit(near t: Double, within reach: Double) -> (time: Double, strength: Float) {
        let c = t / SoundShape.grainStep, a = max(0, Int(c - reach / SoundShape.grainStep)), b = min(attack.count - 1, Int(c + reach / SoundShape.grainStep))
        guard a < b else { return (t, 0) }
        var best = 0, top: Float = 0
        for i in a...b {
            // Closer ones count more.
            let far = Float((Double(i) - c) * SoundShape.grainStep / (reach * 1.5)), v = attack[i] * (1 - far * far)
            if v > top { top = v; best = i }
        }
        return top > 0 ? (Double(best) * SoundShape.grainStep, attack[best]) : (t, 0)
    }
}

extension Analysis {
    /// A sudden hit: a drum, a chord, a slam.
    public struct Hit: Sendable, Hashable, Codable {
        public let time: Double
        /// 0…1, 1 for the strongest ones of the file.
        public let strength: Double
    }

    /// The hits in a sound, for cutting to accents. Leave out the weaker ones by `strength`.
    public static func onsets(_ item: MediaItem, project: ID) throws -> [Hit] {
        let s = try SoundShape(item, project: project), e = s.rise
        guard e.count > 10, let top = e.max(), top > 0 else { return [] }
        let around = Rhythm.average(e, Int(0.3 / SoundShape.step)), strong = max(Rhythm.part(e.filter { $0 > top / 50 }, 0.98), top / 4)
        var out: [Hit] = []
        for i in 2..<e.count - 2 where e[i] >= e[i - 1] && e[i] > e[i + 1] && e[i] >= e[i - 2] && e[i] > e[i + 2] && e[i] > around[i] * 1.5 + strong * 0.06 {
            let h = s.hit(near: Double(i) * SoundShape.step, within: 0.025), v = min(1, Double((e[i] - around[i] / 2) / strong))
            if let l = out.last, h.time - l.time < 0.05 {
                if v > l.strength { out[out.count - 1] = Hit(time: h.time, strength: v) }
            } else { out.append(Hit(time: h.time, strength: v)) }
        }
        return out
    }

    /// The beat of a piece of music, as seconds into the file. Without a beat the lists are empty and the tempo is 0. Songs can be counted twice as
    /// fast or half as fast; `bpm` says which way it should be.
    public static func beats(_ item: MediaItem, project: ID, near bpm: Double? = nil) throws -> Beats { Rhythm.beats(try SoundShape(item, project: project), near: bpm) }

    /// The first of these files that has a clear beat. People who talk can seem to have one, too: they come last.
    public static func music(_ files: [MediaItem], project: ID, near bpm: Double? = nil) throws -> (item: MediaItem, beats: Beats)? {
        var spare: (item: MediaItem, beats: Beats)?
        for m in files {
            // (One that can't be read is a problem only when it is the only one.)
            let b: Beats
            do { b = try beats(m, project: project, near: bpm) } catch { if files.count == 1 { throw error } else { continue } }
            guard b.found else { continue }
            if files.count == 1 || !isSpoken(m, project: project) { return (m, b) }
            spare = spare ?? (m, b)
        }
        return spare
    }
}

/// Finds the pulse: its tempo from how the sound repeats itself, then the beats along the hits.
enum Rhythm {
    static func beats(_ s: SoundShape, near wanted: Double? = nil) -> Analysis.Beats {
        // A steady tone has no hits at all, only traces of the arithmetic.
        guard s.seconds > 2, part(s.rise, 0.995) > 1 else { return none(0) }
        let e = pulses(s.rise)
        guard let pulse = tempo(e) else { return none(0) }
        // Anything repeats itself a little by chance, the more so the shorter it is: speech reaches 0.08 in half a minute, music 0.3 and
        // more. Music under a voice repeats weakly, but keeps doing it many beats later, as chance never does.
        guard isBeat(pulse.strength, pulse.lasting, s.seconds) else { return none(pulse.strength) }
        // The bass says best which of the hits are the beats.
        let deep = pulses(zip(s.rise, s.bass).map { $0 + 1.5 * $1 }), led = follow(deep, pulse.period), even = grid(deep, pulse.period)
        let steady = pulse.lasting > pulse.strength * 0.4 && holds(even, led, deep)
        let found = onKicks(steady ? even : led, s, pulse.period).map { Double($0) * SoundShape.step }
        guard found.count >= 4 else { return none(pulse.strength) }
        let beats = counted(settle(found, pulse.period * SoundShape.step, s, steady: steady), s, near: wanted)
        guard beats.count >= 4, let a = beats.first, let b = beats.last else { return none(pulse.strength) }
        let bpm = 60 * Double(beats.count - 1) / (b - a)
        return Analysis.Beats(bpm: (bpm * 100).rounded() / 100, beats: beats, bars: bars(beats, s), confidence: min(1, pulse.strength))
    }

    static func isBeat(_ strength: Double, _ lasting: Double, _ seconds: Double) -> Bool {
        strength > 0.08 + 2.7 / seconds || lasting > max(0.03, 2.1 / seconds)
    }

    private static func none(_ sure: Double) -> Analysis.Beats {
        Analysis.Beats(bpm: 0, beats: [], bars: [], confidence: max(0, min(1, sure)))
    }

    // MARK: Small helpers

    /// The mean over `reach` values on both sides.
    static func average(_ x: [Float], _ reach: Int) -> [Float] {
        var sum = [Double](repeating: 0, count: x.count + 1)
        for i in x.indices { sum[i + 1] = sum[i] + Double(x[i]) }
        return x.indices.map { i in let a = max(0, i - reach), b = min(x.count, i + reach + 1); return Float((sum[b] - sum[a]) / Double(b - a)) }
    }

    /// The value that this part of the list lies below.
    static func part(_ x: [Float], _ p: Double) -> Float {
        guard !x.isEmpty else { return 0 }
        return x.sorted()[min(x.count - 1, Int(Double(x.count) * p))]
    }

    /// The middle value, or with weights the one that half of the weight lies below.
    static func median(_ x: [Double], _ weights: [Double]? = nil) -> Double {
        guard let w = weights else { return x.isEmpty ? 0 : x.sorted()[x.count / 2] }
        let order = x.indices.sorted { x[$0] < x[$1] }, half = w.reduce(0, +) / 2
        var sum = 0.0
        for i in order { sum += w[i]; if sum >= half { return x[i] } }
        return 0
    }

    // MARK: Tempo

    /// How alike the hits are to themselves a while later, from 0 to 1.
    private static func alike(_ e: [Float], _ lag: Int, _ all: Float) -> Float {
        guard lag >= 0, lag < e.count - 1, all > 0 else { return 0 }
        var v: Float = 0
        e.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress!, 1, $0.baseAddress! + lag, 1, &v, vDSP_Length(e.count - lag)) }
        return v / all * Float(e.count) / Float(e.count - lag)
    }

    /// The hits without their slow ups and downs, a little softened, of average size 1.
    static func pulses(_ rise: [Float]) -> [Float] {
        let around = average(rise, Int(0.5 / SoundShape.step))
        var e = rise.indices.map { rise[$0] - around[$0] }, soft = e
        for i in 2..<max(2, e.count - 2) { soft[i] = (e[i - 2] + 3 * e[i - 1] + 4 * e[i] + 3 * e[i + 1] + e[i + 2]) / 12 }
        var mean: Float = 0, size: Float = 0
        vDSP_normalize(soft, 1, &e, 1, &mean, &size, vDSP_Length(e.count))
        return size > 0 ? e : rise.map { _ in 0 }
    }

    /// Steps from beat to beat; how clearly the sound repeats with them; and how much of that is left five and more beats later.
    static func tempo(_ e: [Float]) -> (period: Double, strength: Double, lasting: Double)? {
        let all = alike(e, 0, 1), shortest = Int(60 / 220 / SoundShape.step), longest = Int(60 / 45 / SoundShape.step), most = min(e.count * 3 / 4, longest * 34)
        guard all > 0, most > longest * 2 else { return nil }
        // Without its slow part: words are not evenly spaced, but they come in groups.
        let raw = (0...most).map { alike(e, $0, all) }, slow = average(raw, Int(0.6 / SoundShape.step)), r = raw.indices.map { raw[$0] - slow[$0] }
        /// How well a period repeats, up to 32 times. The later ones count less, or as much.
        func repeats(_ period: Double, _ fade: Double) -> Double {
            var sum = 0.0, weights = 0.0
            for n in 1...32 {
                let x = period * Double(n), i = Int(x), f = Float(x - Double(i))
                guard i + 1 < r.count else { break }
                let w = pow(Double(n), -fade)
                sum += Double(r[i] + (r[i + 1] - r[i]) * f) * w; weights += w
            }
            return sum / weights
        }
        var rough = 0.0, top = 0.0
        for period in stride(from: Double(shortest), through: Double(longest), by: 0.1) {
            // Music repeats most of all after one, two and four beats. Around 120 a minute is the most usual.
            let i = Int(period.rounded()), k = Int((period * 2).rounded()), m = min(r.count - 1, Int((period * 4).rounded()))
            let near = Double(r[i] + 0.6 * r[k] + 0.4 * r[m]) / 2, octaves = log2(60 / (period * SoundShape.step) / 118)
            let v = (near + repeats(period, 0.5)) * exp(-0.5 * pow(octaves / 0.8, 2))
            if v > top { top = v; rough = period }
        }
        guard rough > 0 else { return nil }
        // Many beats later a small error is many times as large: that makes the tempo exact.
        let near = stride(from: rough - 0.15, through: rough + 0.15, by: 0.005).map { ($0, repeats($0, 0)) }, period = near.max { $0.1 < $1.1 }?.0 ?? rough
        func at(_ n: Int) -> Double? { let i = Int((period * Double(n)).rounded()); return i > 0 && i + 1 < r.count ? Double(max(r[i - 1], r[i], r[i + 1])) : nil }
        let strength = [1, 2, 4].compactMap(at).max() ?? 0, later = (5...32).compactMap { n -> Double? in
            let i = Int((period * Double(n)).rounded())
            return i < r.count ? Double(r[i]) : nil
        }
        return (period, strength, later.count > 3 ? later.reduce(0, +) / Double(later.count) : 0)
    }

    // MARK: Beats

    /// The chain of steps that hits the most and keeps the tempo best (Ellis, “Beat tracking by dynamic programming”).
    private static func follow(_ e: [Float], _ period: Double) -> [Int] {
        let n = e.count, near = max(1, Int(period / 2)), far = Int(period * 2)
        guard n > far else { return [] }
        // What it costs to come after a gap, from the longest to the shortest.
        let cost: [Float] = stride(from: far, through: near, by: -1).map { let l = log(Double($0) / period); return Float(-100 * l * l) }
        var score = e, from = [Int](repeating: -1, count: n), sums = [Float](repeating: 0, count: cost.count)
        let first = e.indices.first { e[$0] > 0.5 } ?? 0
        score.withUnsafeMutableBufferPointer { s in
            guard let p = s.baseAddress else { return }
            for t in 0..<n {
                let a = t - far, skip = max(0, -a), count = cost.count - skip
                guard count > 0, t > first else { continue }
                var top: Float = 0, at: vDSP_Length = 0
                cost.withUnsafeBufferPointer { vDSP_vadd(p + a + skip, 1, $0.baseAddress! + skip, 1, &sums, 1, vDSP_Length(count)) }
                vDSP_maxvi(sums, 1, &top, &at, vDSP_Length(count))
                // Before the first hit there is nothing to follow.
                if a + skip + Int(at) >= first - 2 { p[t] += top; from[t] = a + skip + Int(at) }
            }
        }
        // The last beat: the best end within the last two periods.
        let tail = max(0, n - far)
        guard var t = (tail..<n).max(by: { score[$0] < score[$1] }) else { return [] }
        var out = [t]
        while from[t] >= 0 { t = from[t]; out.append(t) }
        out.reverse()
        // Beats that hit nothing at the ends are guesses.
        let hits = out.map { e[max(0, $0 - 3)...min(n - 1, $0 + 3)].max() ?? 0 }, weak = 0.4 * Float(median(hits.map(Double.init)))
        var a = 0, b = out.count - 1
        while b - a > 3, hits[b] < weak { b -= 1 }
        while b - a > 3, hits[a] < weak { a += 1 }
        return Array(out[a...b])
    }

    /// Beats exactly one period apart, from where they hit the most. Many notes in a row can be equally loud: then the piece begins on a beat.
    private static func grid(_ e: [Float], _ period: Double) -> [Int] {
        let sums = (0..<Int(period.rounded(.up))).map { a -> Float in
            var sum: Float = 0, t = Double(a)
            while Int(t.rounded()) < e.count { sum += e[Int(t.rounded())]; t += period }
            return sum
        }
        guard let top = sums.max(), let first = firstHit(e) else { return [] }
        let near = Double(first).truncatingRemainder(dividingBy: period)
        let best = sums.indices.max { a, b in
            func value(_ i: Int) -> Float { let d = abs(Double(i) - near); return sums[i] + (min(d, period - d) < 3 ? 0.15 * top : 0) }
            return value(a) < value(b)
        } ?? 0
        return stride(from: Double(best), to: Double(e.count) - 0.5, by: period).map { Int($0.rounded()) }
    }

    private static func firstHit(_ e: [Float]) -> Int? {
        guard e.count > 2 else { return nil }
        return (1..<e.count - 1).first { e[$0] > 1.5 && e[$0] >= e[$0 - 1] && e[$0] > e[$0 + 1] }
    }

    /// Whether the grid hits about as much as the beats that were followed, all along. It doesn't where the tempo or the piece changes.
    private static func holds(_ grid: [Int], _ led: [Int], _ e: [Float]) -> Bool {
        guard led.count > 8, let a = led.first, let b = led.last else { return true }
        func sum(_ x: [Int], _ r: Range<Int>) -> Double { x.reduce(0) { r.contains($1) ? $0 + Double(max(0, e[$1])) : $0 } }
        let length = max(1, (b - a) / max(1, led.count / 16)), all = sum(led, a..<b + 1) / Double(b - a + 1) * Double(length)
        var good = 0, bad = 0
        for from in stride(from: a, to: b, by: length) {
            let l = sum(led, from..<from + length), g = sum(grid, from..<from + length)
            guard l > all * 0.3 else { continue }
            if g > l * 0.4 { good += 1 } else { bad += 1 }
        }
        return bad * 5 <= good
    }

    /// At half the speed of a fast song the beats can sit on its snares: they belong on the kick drum between those.
    private static func onKicks(_ beats: [Int], _ s: SoundShape, _ period: Double) -> [Int] {
        guard period * SoundShape.step > 0.57, beats.count > 6 else { return beats }
        func top(_ x: [Float], _ i: Int) -> Double { let a = max(0, i - 4), b = min(x.count - 1, i + 4); return a <= b ? Double(x[a...b].max() ?? 0) : 0 }
        let between = zip(beats, beats.dropFirst()).map { ($0 + $1) / 2 }
        let bass = beats.reduce(0) { $0 + top(s.bass, $1) } / Double(beats.count), all = beats.reduce(0) { $0 + top(s.rise, $1) } / Double(beats.count)
        let bass2 = between.reduce(0) { $0 + top(s.bass, $1) } / Double(between.count), all2 = between.reduce(0) { $0 + top(s.rise, $1) } / Double(between.count)
        guard bass2 > bass * 1.5, all2 > all * 0.5 else { return beats }
        // Each on the hit nearest to the middle.
        return between.map { m in ((max(0, m - 5)...min(s.rise.count - 1, m + 5)).max { s.rise[$0] < s.rise[$1] }) ?? m }
    }

    /// Moves the beats to where the hits begin, and to an even grid when the music was made to one.
    private static func settle(_ found: [Double], _ period: Double, _ s: SoundShape, steady: Bool) -> [Double] {
        let hits = found.map { s.hit(near: $0, within: 0.03) }, clear = hits.map { Double($0.strength) }, enough = max(1e-3, Double(part(hits.map(\.strength), 0.8)) * 0.35)
        // The spectrum notices a hit a little late or early; the clear ones tell how much.
        let off = median(zip(found, hits).filter { Double($1.strength) >= enough }.map { $1.time - $0 })
        let times = zip(found, hits).map { Double($1.strength) >= enough ? $1.time : $0 + off }
        // Drums say more about the time than a bow that sets in slowly.
        let weights = clear.map { v -> Double in let w = max(0.1, min(4, v / enough)); return w * w }

        // One line through all of them: beat number → time. The numbers follow the gaps, as one may be missing.
        var number = [0]
        for i in 1..<times.count { number.append(number[i - 1] + max(1, Int(((times[i] - times[i - 1]) / period).rounded()))) }
        let x = number.map(Double.init)
        guard let line = fit(x, times, weights) else { return times }
        let away = zip(x, times).map { $1 - line.a - line.b * $0 }, usual = median(away.map(abs), weights)
        // A slow drift shows when neighbours are off to the same side.
        var drift = 0.0
        for i in stride(from: 0, to: away.count - 7, by: 4) { drift = max(drift, abs(median(Array(away[i..<i + 8]), Array(weights[i..<i + 8])))) }
        if steady ? drift < 0.02 || usual < 0.003 : drift < 0.014 && usual < 0.009 {
            // From the first sound to the last one, also where the beat can't be heard.
            let a: Double = (s.audible.lowerBound - 0.02 - line.a) / line.b, b: Double = (s.audible.upperBound - line.a) / line.b
            let first = Int(a.rounded(.up)), grid = (first...max(first, Int(b.rounded(.down)))).map { n -> Double in line.a + line.b * Double(n) }
            return grid.filter { $0 > -0.02 && $0 <= s.seconds }.map { max(0, $0) }
        }
        // Played by people: each beat where it is hit, or where its neighbours say.
        return times.indices.map { i in
            let near = max(0, i - 6)...min(times.count - 1, i + 6)
            let w = near.map { k -> Double in let far = Double(k - i) / 7; return weights[k] * pow(1 - abs(far * far * far), 3) }
            guard let l = fit(Array(x[near]), Array(times[near]), w) else { return times[i] }
            let expected = l.a + l.b * x[i]
            return clear[i] >= enough && abs(times[i] - expected) < 0.03 ? times[i] : expected
        }
    }

    /// The straight line through points, hardly bothered by a few that are far off.
    private static func fit(_ x: [Double], _ y: [Double], _ w: [Double]) -> (a: Double, b: Double)? {
        var v = w, out: (a: Double, b: Double)?
        for _ in 0..<6 {
            var sw = 0.0, sx = 0.0, sy = 0.0
            for i in x.indices { sw += v[i]; sx += v[i] * x[i]; sy += v[i] * y[i] }
            guard sw > 0 else { return out }
            let mx = sx / sw, my = sy / sw
            var xx = 0.0, xy = 0.0
            for i in x.indices { xx += v[i] * (x[i] - mx) * (x[i] - mx); xy += v[i] * (x[i] - mx) * (y[i] - my) }
            guard xx > 0 else { return out }
            let b = xy / xx, a = my - b * mx
            out = (a, b)
            let away = x.indices.map { abs(y[$0] - a - b * x[$0]) }, limit = max(0.002, median(away) * 4)
            for i in x.indices { let r = away[i] / limit; v[i] = r < 1 ? w[i] * pow(1 - r * r, 2) : 0 }
        }
        return out
    }

    /// Twice or half as many beats fit a song as well, and the search prefers what is near 120 a minute. What plays on the beats and between
    /// them tells which it is: a slow song has kick and snare on every other one and only a cymbal or a plucked string in between, a fast one
    /// has a drum between them that is as strong as theirs.
    private static func counted(_ beats: [Double], _ s: SoundShape, near wanted: Double?) -> [Double] {
        guard beats.count >= 8, let first = beats.first, let last = beats.last else { return beats }
        let gap = (last - first) / Double(beats.count - 1)
        func strength(_ times: [Double]) -> [Double] { [s.rise, s.bass, s.snap].map { x in times.reduce(0) { $0 + peak(x, $1) } / Double(max(1, times.count)) } }
        let halves = [0, 1].map { a in stride(from: a, to: beats.count, by: 2).map { beats[$0] } }, power = halves.map(strength)
        let between = zip(beats, beats.dropFirst()).map { ($0 + $1) / 2 }
        var twice: [Double] { (beats + between + [first - gap / 2, last + gap / 2].filter { s.audible.contains($0) }).sorted() }
        if let wanted, wanted > 0 {
            let k = 60 / gap / wanted
            return k > 1.42 ? counted(halves[power[0][0] + power[0][1] >= power[1][0] + power[1][1] ? 0 : 1], s, near: wanted) : (k < 0.7 && gap > 0.2 ? counted(twice, s, near: wanted) : beats)
        }
        if gap < 0.55 {
            // Weaker in every way: the bass, the snap of a snare, and all together.
            for (a, b) in [(0, 1), (1, 0)] where zip(power[a], power[b]).allSatisfy({ $0 < $1 * 0.6 }) { return halves[b] }
        } else if gap > 0.62 {
            let m = strength(between), all = zip(power[0], power[1]).map { ($0 + $1) / 2 }
            if m[0] > all[0] * 0.9 || m[0] > all[0] * 0.55 && m[1] > all[1] * 0.8 { return twice }
        }
        return beats
    }

    /// The highest value around a moment.
    private static func peak(_ x: [Float], _ t: Double) -> Double {
        let c = Int((t / SoundShape.step).rounded()), a = max(0, c - 5), b = min(x.count - 1, c + 7)
        return a <= b ? Double(x[a...b].max() ?? 0) : 0
    }

    // MARK: Bars

    /// The first beats of the bars: where the bass comes in and the harmony changes, and no snare. Bars have four beats, or three
    /// when the sound clearly repeats after three.
    private static func bars(_ beats: [Double], _ s: SoundShape) -> [Double] {
        func sound(_ a: Double, _ b: Double) -> [Float] {
            var n = [Float](repeating: 0, count: 12)
            let i = max(0, Int(a / SoundShape.noteStep)), k = min(s.notes.count, max(i + 1, Int(b / SoundShape.noteStep)))
            if i < k { for f in s.notes[i..<k] { for j in 0..<12 { n[j] += f[j] } } }
            // What all notes share is noise.
            let least = n.min() ?? 0
            return n.map { $0 - least }
        }
        func change(_ a: [Float], _ b: [Float]) -> Double {
            var ab: Float = 0, aa: Float = 0, bb: Float = 0
            for j in 0..<12 { ab += a[j] * b[j]; aa += a[j] * a[j]; bb += b[j] * b[j] }
            return aa > 0 && bb > 0 ? Double(1 - ab / sqrtf(aa * bb)) : 0
        }
        func even(_ x: [Double]) -> [Double] {
            let n = Double(max(1, x.count)), mean = x.reduce(0, +) / n
            let spread = sqrt(x.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / n)
            return x.map { v -> Double in spread > 1e-6 ? max(-2.5, min(2.5, (v - mean) / spread)) : 0 }
        }
        let gap = beats.count > 1 ? (beats[beats.count - 1] - beats[0]) / Double(beats.count - 1) : 0.5
        let deep = even(beats.map { peak(s.bass, $0) }), bright = even(beats.map { peak(s.snap, $0) }), loud = even(beats.map { peak(s.rise, $0) })
        let chord = even(beats.map { change(sound($0 - 2 * gap, $0 - 0.05), sound($0 + 0.05, $0 + 2 * gap)) })
        func best(_ n: Int) -> Int {
            // What each beat of the bar is like on average.
            let means = (0..<n).map { p in [deep, bright, loud, chord].map { x -> Double in let v = stride(from: p, to: x.count, by: n).map { x[$0] }; return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) } }
            // One beat that sounds different from the others, which are all alike, is the first: so it is with a metronome.
            let odd = means.indices.map { p -> Double in
                let d = (0..<3).map { j -> Double in means[p][j] - (means.map { $0[j] }.reduce(0, +) - means[p][j]) / Double(n - 1) }
                return sqrt(d.map { $0 * $0 }.reduce(0, +))
            }
            let order = odd.indices.sorted { odd[$0] > odd[$1] }
            if odd[order[0]] > 1, odd[order[0]] > odd[order[1]] * 2.4 { return order[0] }
            // Most pieces begin with a bar.
            let start = beats.indices.first { loud[$0] > -1 } ?? 0
            let accent = means.indices.map { p -> Double in let m = means[p]; return m[0] - 0.5 * m[1] + 1.2 * m[3] + (p == start % n ? 0.3 : 0) }
            return accent.indices.max { accent[$0] < accent[$1] } ?? 0
        }
        /// How alike beats are to those n later.
        func again(_ n: Int) -> Double {
            guard beats.count > n * 3 else { return 0 }
            var sum = 0.0
            for x in [deep, bright, chord] { for i in 0..<beats.count - n { sum += x[i] * x[i + n] } }
            return sum / Double(beats.count - n) / 3
        }
        let n = again(3) > max(again(2), again(4)) + 0.2 ? 3 : 4
        return stride(from: best(n), to: beats.count, by: n).map { beats[$0] }
    }
}
