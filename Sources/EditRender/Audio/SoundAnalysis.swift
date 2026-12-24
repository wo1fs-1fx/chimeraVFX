import Accelerate
import EditCore
import Foundation

/// What pictures want to know about the sound: how loud it is and which frequencies are in it. It listens to the mix in pieces of a
/// third of a second and keeps them; while nobody waits it goes a piece ahead. Every answer depends only on the mix around the
/// moment, so it is the same each time, however pictures are drawn.
final class SoundAnalysis: @unchecked Sendable {
    private struct Page {
        /// Both sides together.
        let sound: [Float]
        /// The power of every 256 samples.
        let power: [Float]
    }
    private static let page = 1 << 14, step = 256
    /// Spectra lie on a grid of 60 a second.
    private static let hop = 800, size = 4096, bands = 64

    private let plan: SoundPlan
    private weak var pool: SourcePool?
    /// Held while mixing, and while looking at what is there.
    private let work = NSLock(), lock = NSCondition()
    private var session: MixSession?
    private var pages: [Int: Page] = [:], latest: [Int] = []
    private var columns: [Int: [Float]] = [:]
    private var asked: Set<Int> = []
    /// Until when the main thread waits, once for all that one question needs. Only it uses this.
    private var patience = Date.distantPast
    private static let ahead = DispatchQueue(label: "chimeraedit.sound.analysis", qos: .userInitiated, attributes: .concurrent)

    init(_ plan: SoundPlan, _ pool: SourcePool) { self.plan = plan; self.pool = pool }

    // MARK: Answers

    /// 0 is silence, usual music swings up to about 1.
    func loudness(at t: Double) -> Double {
        guard !plan.voices.isEmpty, abs(t) < 1e7 else { return 0 }
        begin()
        // The power over a soft window that counts 50 ms.
        let center = t * Mixer.rate, half = 2400.0, step = Double(SoundAnalysis.step)
        var sum = 0.0, all = 0.0
        for j in Int((center - half) / step)...Int((center + half) / step) {
            let d = (Double(j) + 0.5) * step - center
            guard abs(d) < half else { continue }
            let w = 0.5 + 0.5 * cos(.pi * d / half), k = j.floored(by: SoundAnalysis.page / SoundAnalysis.step)
            all += w
            if let p = page(k) { sum += w * Double(p.power[j - k * SoundAnalysis.page / SoundAnalysis.step]) }
        }
        return min(1, pow((sum / max(1e-9, all)).squareRoot() / 0.3, 0.8))
    }

    func spectrum(at t: Double) -> (bands: [Float], wave: [Float]) {
        let n = SoundAnalysis.bands
        guard !plan.voices.isEmpty, abs(t) < 1e7 else { return ([Float](repeating: 0, count: n), [Float](repeating: 0, count: 64)) }
        begin()
        let place = t * Mixer.rate / Double(SoundAnalysis.hop), g = Int((place + 1e-6).rounded(.down)), part = Float(max(0, place - Double(g)))
        var out = bars(g)
        if part > 0.001 { let next = bars(g + 1); for i in 0..<n { out[i] += (next[i] - out[i]) * part } }
        return (out, wave(at: Int(t * Mixer.rate)))
    }

    private func begin() { if Thread.isMainThread { patience = Date(timeIntervalSinceNow: 0.05) } }

    /// Bars that jump up at once and then fall, faster and faster: the highest of the last third of a second, each minus how far it has fallen.
    private func bars(_ g: Int) -> [Float] {
        var out = column(g)
        for k in 1...17 {
            let x = Float(k), fall = 0.02 * x + 0.0022 * x * x, old = column(g - k)
            for i in out.indices { out[i] = max(out[i], old[i] - fall) }
        }
        return out
    }

    /// 64 averages of 16 samples each, from the last place before `at` where the wave rises through zero.
    private func wave(at: Int) -> [Float] {
        let width = 16, first = at.floored(by: width) - 65, x = sound(first * width, 130 * width)
        var row = [Float](repeating: 0, count: 130)
        for i in 0..<130 { x.withUnsafeBufferPointer { p in if let b = p.baseAddress { vDSP_meanv(b + i * width, 1, &row[i], vDSP_Length(width)) } } }
        let start = (1...65).last { row[$0 - 1] < 0 && row[$0] >= 0 } ?? 65
        return row[start..<(start + 64)].map { max(-1, min(1, $0 * 1.4)) }
    }

    // MARK: Spectra

    private static let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2))
    private static let window: [Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
    /// Where each band begins, in bins: from 40 Hz to 16 kHz.
    private static let edges: [Float] = (0...bands).map { Float(40 * pow(400, Double($0) / Double(bands)) * Double(size) / Mixer.rate) }

    /// The levels of the bands around a point of the grid, 0…1.
    private func column(_ g: Int) -> [Float] {
        lock.lock()
        let known = columns[g]
        lock.unlock()
        if let known { return known }
        let n = SoundAnalysis.size, half = n / 2, bands = SoundAnalysis.bands
        guard g >= 0, let setup = SoundAnalysis.setup else { return [Float](repeating: 0, count: bands) }
        var isWhole = true
        var x = sound(g * SoundAnalysis.hop - half, n, &isWhole), out = [Float](repeating: 0, count: bands)
        var re = [Float](repeating: 0, count: half), im = re, total = [Float](repeating: 0, count: half + 1)
        vDSP_vmul(x, 1, SoundAnalysis.window, 1, &x, 1, vDSP_Length(n))
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { q in x.withUnsafeBufferPointer { p in
            guard let a = r.baseAddress, let b = q.baseAddress, let c = p.baseAddress else { return }
            var s = DSPSplitComplex(realp: a, imagp: b)
            c.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(half)) }
            vDSP_fft_zrip(setup, &s, 1, 12, FFTDirection(FFT_FORWARD))
            a[0] = 0; b[0] = 0
            vDSP_zvmags(&s, 1, a, 1, vDSP_Length(half))
        } } }
        // A sine at full scale has a power of 1. Added up over the frequencies, so that narrow bands can take parts of a bin.
        let scale = 8 / (3 * Float(n) * Float(n))
        var sum: Float = 0
        for i in 0..<half { sum += re[i] * scale; total[i + 1] = sum }
        func upTo(_ bin: Float) -> Float { let y = min(Float(half) - 1, bin + 0.5), i = Int(y); return total[i] + (total[i + 1] - total[i]) * (y - Float(i)) }
        for b in 0..<bands {
            let power = max(0, upTo(SoundAnalysis.edges[b + 1]) - upTo(SoundAnalysis.edges[b]))
            // High bands have less power in music but are heard as well: 2 dB more for each octave.
            let level = 10 * log10f(power + 1e-10) + 2 * (Float(b) * 8.64 / Float(bands) - 4.6)
            out[b] = max(0, min(1, (level + 58) / 48))
        }
        if isWhole {
            lock.lock()
            if columns.count > 2000 { columns.removeAll() }
            columns[g] = out
            lock.unlock()
        }
        return out
    }

    // MARK: The mix

    private func sound(_ from: Int, _ count: Int) -> [Float] { var whole = true; return sound(from, count, &whole) }
    private func sound(_ from: Int, _ count: Int, _ isWhole: inout Bool) -> [Float] {
        var out = [Float](repeating: 0, count: count), at = from
        let size = SoundAnalysis.page
        while at < from + count {
            let k = at.floored(by: size), n = min((k + 1) * size, from + count) - at
            if let p = page(k) { out.replaceSubrange((at - from)..<(at - from + n), with: p.sound[(at - k * size)..<(at - k * size + n)]) } else { isWhole = false }
            at += n
        }
        return out
    }

    /// nil when it isn't known yet and this is the main thread, which must not wait long.
    private func page(_ k: Int) -> Page? {
        guard k >= 0 else { return Page(sound: [Float](repeating: 0, count: SoundAnalysis.page), power: [Float](repeating: 0, count: SoundAnalysis.page / SoundAnalysis.step)) }
        lock.lock()
        let known = pages[k]
        lock.unlock()
        if let known {
            prepare(k + 1)
            return known
        }
        if Thread.isMainThread {
            prepare(k)
            lock.lock(); defer { lock.unlock() }
            while pages[k] == nil, lock.wait(until: patience) {}
            return pages[k]
        }
        let p = make(k)
        prepare(k + 1)
        return p
    }

    /// Makes a piece in the background.
    private func prepare(_ k: Int) {
        lock.lock()
        let isNew = pages[k] == nil && asked.insert(k).inserted
        lock.unlock()
        guard isNew, Double(k * SoundAnalysis.page) / Mixer.rate < plan.end else { return }
        SoundAnalysis.ahead.async { [weak self] in
            guard let self else { return }
            _ = self.make(k)
            self.lock.lock()
            self.asked.remove(k)
            self.lock.unlock()
        }
    }

    private func make(_ k: Int) -> Page? {
        work.lock(); defer { work.unlock() }
        lock.lock()
        let known = pages[k]
        lock.unlock()
        guard known == nil, let pool else { return known }
        let size = SoundAnalysis.page, step = SoundAnalysis.step, first = k * size
        let s = session.flatMap { $0.position == first ? $0 : nil } ?? MixSession(plan, at: first, pool, waits: true)
        session = s
        let both = Stereo(size)
        for i in stride(from: 0, to: size, by: MixSession.size) { _ = s.next(both.l + i, both.r + i) }
        let power = (0..<(size / step)).map { (Dynamics.power(both.l + $0 * step, step) + Dynamics.power(both.r + $0 * step, step)) / 2 }
        both.l.add(both.r, size)
        both.l.scale(0.5, size)
        let p = Page(sound: Array(UnsafeBufferPointer(start: both.l, count: size)), power: power)
        lock.lock()
        pages[k] = p
        latest.append(k)
        if latest.count > 60 { pages[latest.removeFirst()] = nil }
        lock.broadcast()
        lock.unlock()
        return p
    }
}
