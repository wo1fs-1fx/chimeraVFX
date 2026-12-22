import Accelerate
import Foundation

/// Another speed for a sound at the same pitch: a phase vocoder.
///
/// Overlapping pieces of the source are laid down at another spacing. So that each frequency goes on where the piece before left
/// it, the pieces' spectra are turned: by how the last output piece lies to the source one step earlier. Neighbouring
/// frequencies are turned together (their turns are averaged over a few bins), which keeps waves and pulses in shape, and both
/// channels get the same turn, which keeps the stereo image.
///
/// Attacks (drum hits, consonants) keep their place and their sharpness: around each one the source runs at its own speed, and
/// frequencies that suddenly get louder start afresh instead of going on from before. The time this takes or saves is made up between attacks.
///
/// Below 1200 Hz the pieces are long (85 ms, to keep low notes apart), above short (43 ms, for timing).
///
/// The result depends only on the source and the speed, not on where reading starts or how it is cut into blocks: every 2.7
/// seconds the turning begins anew, and the old and the new phases glide into each other over 0.7 seconds.
final class Stretcher: SampleSource {
    private let source: SampleSource
    private let map: StretchMap
    private let pages = PageCache()
    /// Up to three at work in different places, for clips that play the same source at once. The one used last is at the end.
    private var heads: [[Band]] = []

    init(_ source: SampleSource, _ warp: Warp) {
        self.source = source
        map = StretchMap(source, warp)
    }

    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        pages.read(from, count, l, r, wait: wait) { first, out, wait in
            if let i = heads.firstIndex(where: { $0[0].isAt(first) }) { heads.append(heads.remove(at: i)) }
            else if heads.count == 3 { heads.append(heads.removeFirst()) }
            else { heads.append([Band(size: 4096, from: 0, to: 1200), Band(size: 2048, from: 1200, to: .infinity)]) }
            var whole = true
            for b in heads[heads.count - 1] where !b.add(first, PageCache.size, to: out, source, map, wait) { whole = false }
            return whole
        }
    }
}

/// Keeps the latest pieces of a sound that is costly to make, so that it can be read in any order, also backwards.
final class PageCache {
    static let size = 1 << 14
    private let lock = NSLock()
    private var pages: [Int: (sound: Stereo, used: Int)] = [:]
    private var clock = 0, last = Int.min
    private let keep: Int

    init(keep: Int = 12) { self.keep = keep }

    /// `make` fills a page that starts at a position. Pages in a row are cheap for it, jumps are not.
    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool, make: (_ first: Int, _ out: Stereo, _ wait: Bool) -> Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let size = PageCache.size
        var at = from, whole = true
        while at < from + count {
            let page = at.floored(by: size), n = min((page + 1) * size, from + count) - at
            var sound = pages[page]?.sound
            if sound == nil {
                // Going backwards: a few at once, so that there are fewer jumps.
                for p in (page + 1 == last || page == last ? page - 3 : page)...page where pages[p] == nil {
                    let s = Stereo(size)
                    let isWhole = make(p * size, s, wait)
                    if p == page { sound = s; whole = whole && isWhole }
                    if isWhole { pages[p] = (s, clock) }
                }
            }
            last = page
            clock += 1
            if pages[page] != nil { pages[page]?.used = clock }
            while pages.count > keep, let old = pages.min(by: { $0.value.used < $1.value.used }) { pages[old.key] = nil }
            if let sound {
                (l + (at - from)).copy(sound.l + (at - page * size), n)
                (r + (at - from)).copy(sound.r + (at - page * size), n)
            }
            at += n
        }
        return whole
    }
}

/// How the time of a stretched sound runs through its source, both counted in samples.
protocol Warp {
    /// The place in the source at `t`, and when a place in the source comes.
    func source(_ t: Double) -> Double
    func result(_ x: Double) -> Double
    func speed(at t: Double) -> Double
}

struct SteadyWarp: Warp {
    let speed: Double
    func source(_ t: Double) -> Double { t * speed }
    func result(_ x: Double) -> Double { x / speed }
    func speed(at t: Double) -> Double { speed }
}

/// Which moment of the source plays at each moment of the stretched sound: along the warp, but with attacks at their own speed.
final class StretchMap {
    private let source: SampleSource
    private let warp: Warp
    /// Attacks by block of the source.
    private var blocks: [Int: [Double]] = [:]
    private static let block = 1 << 16, step = 64
    /// The time around an attack that runs at its own speed, and the time it takes to make up for it, in samples of the result.
    private static let hold = 1536.0, recovery = 8192.0

    init(_ source: SampleSource, _ warp: Warp) { self.source = source; self.warp = warp }

    func position(_ t: Double, wait: Bool) -> Double {
        let p = warp.source(t), speed = warp.speed(at: t), reach = (StretchMap.hold * 5 + StretchMap.recovery) * max(1, speed) + 4096
        let near = attacks(p - reach, p + reach, wait)
        guard let next = near.firstIndex(where: { $0 > p }) ?? (near.isEmpty ? nil : near.count) else { return p }
        // How far from its place in even time the source is where the holds before and after now end.
        func side(_ i: Int, _ other: Int, _ sign: Double) -> (t: Double, off: Double)? {
            guard near.indices.contains(i) else { return nil }
            let gap = near.indices.contains(other) ? abs(near[other] - near[i]) : .infinity, at = warp.result(near[i])
            let hold = min(StretchMap.hold, 0.35 * gap * min(1, 1 / warp.speed(at: at)))
            return (at + sign * hold, near[i] + sign * hold - warp.source(at + sign * hold))
        }
        let a = side(next - 1, next, 1), b = side(next, next - 1, -1)
        if let a, t <= a.t { return near[next - 1] + (t - warp.result(near[next - 1])) }
        if let b, t >= b.t { return near[next] + (t - warp.result(near[next])) }
        func span(_ off: Double) -> Double { max(StretchMap.recovery, 2 * abs(off) / speed) }
        if let a, let b, a.t + span(a.off) > b.t - span(b.off) { return p + a.off + (b.off - a.off) * (t - a.t) / (b.t - a.t) }
        var off = 0.0
        if let a { off += a.off * max(0, 1 - (t - a.t) / span(a.off)) }
        if let b { off += b.off * max(0, 1 - (b.t - t) / span(b.off)) }
        return p + off
    }

    private func attacks(_ a: Double, _ b: Double, _ wait: Bool) -> [Double] {
        var out: [Double] = []
        let first = Int(a).floored(by: StretchMap.block), final = Int(b).floored(by: StretchMap.block)
        guard final >= first else { return [] }
        for i in first...final { for m in attacks(in: i, wait) where m >= a && m <= b { out.append(m) } }
        return out
    }

    /// Where the sound gets louder all at once: its energy without the lows, over 4 ms, is eight times that of the 27 ms before.
    private func attacks(in block: Int, _ wait: Bool) -> [Double] {
        if let b = blocks[block] { return b }
        let step = StretchMap.step, before = 40, after = 20, steps = StretchMap.block / step + before + after
        let start = block * StretchMap.block - before * step, n = steps * step
        let s = Stereo(n + 1), d = Samples.allocate(capacity: n)
        defer { d.deallocate() }
        let isWhole = source.read(start - 1, n + 1, s.l, s.r, wait: wait)
        var energy = [Float](repeating: 0, count: steps), minus: Float = -0.95
        for x in [s.l, s.r] {
            vDSP_vsma(x, 1, &minus, x + 1, 1, d, 1, vDSP_Length(n))
            for i in 0..<steps { var e: Float = 0; vDSP_svesq(d + i * step, 1, &e, vDSP_Length(step)); energy[i] += e }
        }
        var sum: Float = 0
        let total = [0] + energy.map { e -> Float in sum += e; return sum }
        func mean(_ a: Int, _ b: Int) -> Float { (total[b] - total[a]) / Float(b - a) }
        var rise = [Float](repeating: 0, count: steps)
        for i in 22..<(steps - 3) { rise[i] = mean(i, i + 3) / (max(0, mean(i - 22, i - 2)) + 1e-5) }
        var found: [Double] = []
        for i in before..<(steps - after) where rise[i] > 8 {
            var isTop = true
            for j in (i - 12)...(i + 12) where rise[j] > rise[i] || (rise[j] == rise[i] && j < i) { isTop = false; break }
            guard isTop else { continue }
            // It begins at the step with the largest jump.
            var best = i, jump: Float = 0
            for j in (i - 2)...(i + 4) {
                let q = energy[j] / (energy[j - 1] + 1e-6 + energy[i + 2] * 0.01)
                if q > jump { jump = q; best = j }
            }
            found.append(Double(start + best * step + step / 4))
        }
        if isWhole {
            if blocks.count > 64 { blocks.removeAll() }
            blocks[block] = found
        }
        return found
    }
}

/// One range of frequencies of the stretched sound, made with pieces of one size.
private final class Band {
    /// A spectrum of both channels.
    private final class Spectrum {
        private let rows: Samples, n: Int
        init(_ n: Int) { self.n = n; rows = .allocate(capacity: 4 * n); clear() }
        deinit { rows.deallocate() }
        func side(_ channel: Int, from: Int = 0) -> DSPSplitComplex { DSPSplitComplex(realp: rows + 2 * channel * n + from, imagp: rows + (2 * channel + 1) * n + from) }
        func take(_ o: Spectrum) { rows.copy(o.rows, 4 * n) }
        func clear() { rows.clear(4 * n) }
    }

    private let size: Int, half: Int, hop: Int
    /// The part of the spectrum it works on.
    private let low: Int, bins: Int
    /// Pieces until the turning begins anew, and pieces the change takes.
    private let run: Int, glide: Int
    private let setup: FFTSetup?, order: vDSP_Length
    private let window: Samples, mask: Samples, kernel: [Float]
    /// The source now and one step earlier.
    private let now: Spectrum, before: Spectrum
    /// The last output piece, and that of the turning that ends at a fresh start.
    private var current: Spectrum, older: Spectrum
    private var hasCurrent = false, hasOlder = false
    private let mixed: Spectrum, work: Spectrum
    /// How far the new phases are from the old ones.
    private let shift: Samples
    private let turnR: Samples, turnI: Samples, a: Samples, b: Samples, c: Samples, d: Samples
    private let piece: Stereo, wave: Samples
    /// What was laid down so far, from sample `origin` on, and the next piece.
    private let sum: Stereo
    private var origin = Int.min, next = 0

    init(size: Int, from: Double, to: Double) {
        self.size = size
        half = size / 2; hop = size / 4
        run = (1 << 17) / hop; glide = (1 << 15) / hop
        order = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2))
        kernel = [1, 2, 3, 4, 3, 2, 1].map { $0 / 16 }
        window = .allocate(capacity: size)
        for i in 0..<size { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))) }
        // The two ranges fade into each other over half an octave.
        func above(_ f: Double, _ edge: Double) -> Double {
            if edge <= 0 { return 1 }
            if edge == .infinity { return 0 }
            let x = min(1, max(0, (log2(f / edge) / 0.25 + 1) / 2))
            return x * x * (3 - 2 * x)
        }
        // The transform's scale (2 on the way there, `size` back) and what four overlapping squared windows add up to (1.5).
        let gain = 1 / (2 * Double(size)) / 1.5
        mask = .allocate(capacity: half)
        var used: [Int] = []
        for i in 0..<half {
            let f = Double(max(i, 1)) * Mixer.rate / Double(size), share = i == 0 ? 0 : above(f, from) * (1 - above(f, to))
            mask[i] = Float(share * gain)
            if share > 0 { used.append(i) }
        }
        low = max(1, (used.first ?? 1) - 4)
        bins = min(half, (used.last ?? 1) + 5) - low
        now = Spectrum(half); before = Spectrum(half); current = Spectrum(half); older = Spectrum(half); mixed = Spectrum(half); work = Spectrum(half)
        shift = .allocate(capacity: half); turnR = .allocate(capacity: half); turnI = .allocate(capacity: half)
        a = .allocate(capacity: half + 8); b = .allocate(capacity: half + 8); c = .allocate(capacity: half + 8); d = .allocate(capacity: half + 8)
        for p in [a, b, c, d] { p.clear(half + 8) }
        shift.clear(half)
        piece = Stereo(size + hop)
        wave = .allocate(capacity: size)
        sum = Stereo(PageCache.size + 2 * size)
    }
    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
        for p in [window, mask, shift, turnR, turnI, a, b, c, d, wave] { p.deallocate() }
    }

    /// Goes on from here without starting over.
    func isAt(_ from: Int) -> Bool { from == origin }

    /// Adds `count` samples from `from` on to `out`. False when some of the source was missing.
    func add(_ from: Int, _ count: Int, to out: Stereo, _ source: SampleSource, _ map: StretchMap, _ wait: Bool) -> Bool {
        var whole = true
        let first = (from - half).floored(by: hop) + 1
        if from != origin {
            // Begin at the last fresh start before this place, or at the one before that while the two still glide into each other.
            let start = first.floored(by: run) * run
            next = first - start < glide ? start - run : start
            hasCurrent = false
            hasOlder = false
            sum.clear()
            origin = from
            while next < first { if !lay(source, map, wait, sounds: false) { whole = false } }
        }
        while next * hop - half < from + count { if !lay(source, map, wait, sounds: true) { whole = false } }
        out.l.add(sum.l, count)
        out.r.add(sum.r, count)
        sum.drop(count)
        // After a hole the phases mean nothing: start over next time.
        origin = whole ? from + count : .min
        return whole
    }

    /// Works out the next piece and lays it down.
    private func lay(_ source: SampleSource, _ map: StretchMap, _ wait: Bool, sounds: Bool) -> Bool {
        guard let setup else { return true }
        let k = next, place = k - k.floored(by: run) * run
        next += 1
        let p = Int(map.position(Double(k * hop), wait: wait).rounded())
        let whole = source.read(p - half - hop, size + hop, piece.l, piece.r, wait: wait)
        // Many recordings are the same on both sides.
        let isMono = memcmp(piece.l, piece.r, (size + hop) * 4) == 0
        for (spectrum, from) in [(now, hop), (before, 0)] {
            transform(piece.l + from, spectrum.side(0), setup)
            if isMono {
                spectrum.side(1).realp.copy(spectrum.side(0).realp, half)
                spectrum.side(1).imagp.copy(spectrum.side(0).imagp, half)
            } else { transform(piece.r + from, spectrum.side(1), setup) }
        }
        if place == 0 {
            swap(&current, &older)
            hasOlder = hasCurrent
            hasCurrent = true
            current.take(now)
        } else { turn(current) }
        if hasOlder, place < glide {
            turn(older)
            glideOn(place)
            if sounds { synthesize(mixed, k, isMono, setup) }
        } else if sounds { synthesize(current, k, isMono, setup) }
        return whole
    }

    private func transform(_ x: Samples, _ to: DSPSplitComplex, _ setup: FFTSetup) {
        var s = to
        vDSP_vmul(x, 1, window, 1, wave, 1, vDSP_Length(size))
        wave.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(setup, &s, 1, order, FFTDirection(FFT_FORWARD))
    }

    /// conj(x) * y over both channels, averaged over neighbouring bins, to turnR and turnI.
    private func compare(_ x: Spectrum, _ y: Spectrum) {
        let n = vDSP_Length(bins)
        var sum = DSPSplitComplex(realp: a + 4, imagp: b + 4)
        var x0 = x.side(0, from: low), x1 = x.side(1, from: low), y0 = y.side(0, from: low), y1 = y.side(1, from: low)
        vDSP_zvmul(&x0, 1, &y0, 1, &sum, 1, n, -1)
        vDSP_zvcma(&x1, 1, &y1, 1, &sum, 1, &sum, 1, n)
        vDSP_conv(a + 1, 1, kernel, 1, turnR, 1, n, 7)
        vDSP_conv(b + 1, 1, kernel, 1, turnI, 1, n, 7)
    }

    /// Turns the source's piece so that it goes on from the output piece `y`, which then holds the result.
    private func turn(_ y: Spectrum) {
        let n = vDSP_Length(bins)
        var count = Int32(bins)
        compare(before, y)
        var turn = DSPSplitComplex(realp: turnR, imagp: turnI)
        // Where a frequency gets much louder than what goes on, it starts afresh.
        var n0 = now.side(0, from: low), n1 = now.side(1, from: low)
        vDSP_zvmags(&n0, 1, c + 4, 1, n)
        vDSP_zvmgsa(&n1, 1, c + 4, 1, c + 4, 1, n)
        vDSP_conv(c + 1, 1, kernel, 1, d, 1, n, 7)
        vDSP_zvabs(&turn, 1, wave, 1, n)
        var gate: Float = -5, zero: Float = 0, tiny: Float = 1e-15
        vDSP_vsma(wave, 1, &gate, d, 1, d, 1, n)
        vDSP_vthr(d, 1, &zero, d, 1, n)
        vDSP_vadd(turnR, 1, d, 1, turnR, 1, n)
        vDSP_vsadd(turnR, 1, &tiny, turnR, 1, n)
        vDSP_zvmags(&turn, 1, wave, 1, n)
        vvrsqrtf(wave, wave, &count)
        vDSP_zrvmul(&turn, 1, wave, 1, &turn, 1, n)
        for ch in 0..<2 {
            var x = now.side(ch, from: low), out = y.side(ch, from: low)
            vDSP_zvmul(&x, 1, &turn, 1, &out, 1, n, 1)
        }
    }

    /// Between the old and the new phases, `place` pieces after a fresh start: to `mixed`.
    private func glideOn(_ place: Int) {
        let n = vDSP_Length(bins)
        var count = Int32(bins), turn = DSPSplitComplex(realp: turnR, imagp: turnI)
        compare(older, current)
        vDSP_zvphas(&turn, 1, d, 1, n)
        let whole = 2 * Float.pi
        if place == 0 {
            // The short way round, and the same way for all the bins of one tone (from one dip in the spectrum to the next).
            var last = d[0]
            shift[0] = last
            for i in 1..<bins {
                let isDip = c[4 + i] <= c[3 + i] && c[4 + i] < c[5 + i]
                last = isDip ? d[i] : last + (d[i] - last) - whole * ((d[i] - last) / whole).rounded()
                shift[i] = last
            }
        } else {
            var minus = -whole, part = 1 / whole
            vDSP_vsub(shift, 1, d, 1, d, 1, n)
            vDSP_vsmul(d, 1, &part, wave, 1, n)
            vvnintf(wave, wave, &count)
            vDSP_vsma(wave, 1, &minus, d, 1, d, 1, n)
            vDSP_vadd(shift, 1, d, 1, shift, 1, n)
        }
        let x = Float(place + 1) / Float(glide + 1)
        var way = x * x * (3 - 2 * x)
        vDSP_vsmul(shift, 1, &way, wave, 1, n)
        vvsincosf(turnI, turnR, wave, &count)
        for ch in 0..<2 {
            var y = older.side(ch, from: low), out = mixed.side(ch, from: low)
            vDSP_zvmul(&y, 1, &turn, 1, &out, 1, n, 1)
        }
    }

    private func synthesize(_ y: Spectrum, _ k: Int, _ isMono: Bool, _ setup: FFTSetup) {
        let at = k * hop - half - origin, skip = max(0, -at), n = min(size, sum.count - at) - skip
        guard n > 0 else { return }
        for ch in 0..<(isMono ? 1 : 2) {
            work.clear()
            var from = y.side(ch, from: low), to = work.side(0, from: low), all = work.side(0)
            vDSP_zrvmul(&from, 1, mask + low, 1, &to, 1, vDSP_Length(bins))
            vDSP_fft_zrip(setup, &all, 1, order, FFTDirection(FFT_INVERSE))
            wave.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&all, 1, $0, 2, vDSP_Length(half)) }
            wave.multiply(window, size)
            let place = at + skip
            if ch == 0 { (sum.l + place).add(wave + skip, n) }
            if ch == 1 || isMono { (sum.r + place).add(wave + skip, n) }
        }
    }
}
