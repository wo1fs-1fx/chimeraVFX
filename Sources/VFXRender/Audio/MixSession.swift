import Accelerate
import Foundation
import VFXCore

/// The sources clips play from, shared by everything that mixes them.
final class SourcePool: @unchecked Sendable {
    let store: SoundStore
    private let lock = NSLock()
    private var made: [String: SampleSource] = [:]
    private var order: [String] = []

    init(_ store: SoundStore) { self.store = store }

    /// `make` runs when there is none for the key yet. The ones used last stay.
    private func shared(_ key: String, _ make: () -> SampleSource) -> SampleSource {
        lock.lock(); defer { lock.unlock() }
        order.removeAll { $0 == key }
        order.append(key)
        if let s = made[key] { return s }
        while order.count > 48 { made[order.removeFirst()] = nil }
        let s = make()
        made[key] = s
        return s
    }

    /// What a voice plays, or nil when its file is missing. Those that wait for decoding and those that don't are kept apart,
    /// so that an export never holds up the playback.
    func reader(for v: Voice, in plan: SoundPlan, waits: Bool) -> ClipReader? {
        let c = v.clip, source: SampleSource, key: String
        if c.kind == .comp {
            guard let inner = c.comp.flatMap({ plan.inner[$0] }) else { return nil }
            key = "\(ObjectIdentifier(inner).hashValue)|\(waits)"
            source = shared(key) { CompSound(inner, self) }
        } else {
            guard let item = plan.project.item(c.media), let s = try? store.sound(item, project: plan.project.id) else { return nil }
            key = "\(s.key)|\(waits)"
            source = s
        }
        return ClipReader(c, source) { speed in shared("\(key)|\(speed)") { Stretcher(source, speed: speed) } }
    }
}

/// A composition as the source of a clip.
final class CompSound: SampleSource {
    private let plan: SoundPlan
    private unowned let pool: SourcePool
    private let pages = PageCache()
    private var session: MixSession?

    init(_ plan: SoundPlan, _ pool: SourcePool) { self.plan = plan; self.pool = pool }

    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        let whole = pages.read(from, count, l, r, wait: wait) { first, out, wait in
            let s = session.flatMap { $0.position == first ? $0 : nil } ?? MixSession(plan, at: first, pool, waits: wait)
            session = s
            var whole = true
            for i in stride(from: 0, to: PageCache.size, by: MixSession.size) where !s.next(out.l + i, out.r + i) { whole = false }
            return whole
        }
        // One of a fixed length can end in the middle of a sound.
        if let d = plan.comp.fixedDuration {
            let end = Int((d * Mixer.rate).rounded())
            Fader.apply(Fade(from: end - SoundPlan.edge, to: end, rises: false), from, count, l, r)
        }
        return whole
    }
}

enum Fader {
    /// Multiplies `count` samples of the composition from `at` on by a fade.
    static func apply(_ f: Fade, _ at: Int, _ count: Int, _ l: Samples, _ r: Samples) {
        let a = min(max(f.from - at, 0), count), b = min(max(f.to - at, 0), count)
        // Silent on the far side, untouched on the near one.
        let quiet = f.rises ? 0..<a : b..<count
        (l + quiet.lowerBound).clear(quiet.count)
        (r + quiet.lowerBound).clear(quiet.count)
        guard b > a else { return }
        let n = b - a, g = Samples.allocate(capacity: n)
        defer { g.deallocate() }
        var x = (Float(at + a - f.from) + 0.5) / Float(f.to - f.from), step = 1 / Float(f.to - f.from)
        if !f.rises { x = 1 - x; step = -step }
        if f.shape == .power { x *= .pi / 2; step *= .pi / 2 }
        vDSP_vramp(&x, &step, g, 1, vDSP_Length(n))
        if f.shape == .power { var count = Int32(n); vvsinf(g, g, &count) }
        (l + a).multiply(g, n)
        (r + a).multiply(g, n)
    }
}

/// A composition being mixed from some moment on, block by block. Blocks lie on a fixed grid and settings are read at fixed
/// moments, so the result doesn't depend on how it is asked for.
final class MixSession {
    /// Samples in a block, and between two looks at the settings (5 ms).
    static let size = 1024, step = 256

    let plan: SoundPlan
    /// The sample the next block starts at.
    private(set) var position: Int
    private let pool: SourcePool, waits: Bool
    private let evaluator: Evaluator
    private var active: [VoicePlayer] = []
    private var upcoming: ArraySlice<Voice>

    /// Starts at the block that holds a sample.
    init(_ plan: SoundPlan, at sample: Int, _ pool: SourcePool, waits: Bool) {
        self.plan = plan; self.pool = pool; self.waits = waits
        position = sample.floored(by: MixSession.size) * MixSession.size
        let loudness: @Sendable (Double) -> Double = { [weak pool] t in pool?.loudness(plan, at: t) ?? 0 }
        evaluator = Evaluator(project: plan.project, comp: plan.comp, loudness: plan.hasExpressions ? loudness : nil)
        upcoming = plan.voices[...]
        begin()
    }

    /// Mixes the next block and adds it. False when something in it isn't decoded yet and was left silent.
    func next(_ l: Samples, _ r: Samples) -> Bool {
        begin()
        var whole = true
        for v in active where !v.add(position, l, r, wait: waits) { whole = false }
        position += MixSession.size
        active.removeAll { $0.last <= position }
        return whole
    }

    /// Gets the clips ready that are heard soon. Those that are in the middle already get up to speed first.
    private func begin() {
        while let v = upcoming.first, v.first - VoicePlayer.lead < position + MixSession.size {
            upcoming.removeFirst()
            guard v.last + VoicePlayer.longestTail > position, let reader = pool.reader(for: v, in: plan, waits: waits) else { continue }
            let p = VoicePlayer(v, reader, evaluator, plan, pool)
            guard p.last > position else { continue }
            p.warmUp(to: position, wait: waits)
            active.append(p)
        }
    }
}

/// Plays one clip: its source, through its effects, faded, at its volume and place.
final class VoicePlayer {
    /// The most that effects are late together, and the longest they ring on.
    static let lead = 1 << 16, longestTail = 12 * 48_000
    private static let size = MixSession.size, step = MixSession.step

    /// An effect at work, and how its settings are read.
    private struct Station {
        let unit: SoundUnit
        let effect: Effect, def: EffectDef
        /// Its settings when nothing moves them.
        let fixed: ParamValues?
        /// Samples the effects before it are late.
        let before: Int
    }
    private let voice: Voice
    private let reader: ClipReader
    private let evaluator: Evaluator
    private var stations: [Station] = []
    /// Samples the effects are late: they get their input this much ahead.
    private var delay = 0
    /// Samples the effects need to settle.
    private var warmth = 0
    /// Where it can no longer be heard, with what rings on.
    private(set) var last: Int
    private var hadHole = false
    private let buffer = Stereo(MixSession.size)
    private let isLevel: Bool

    init(_ v: Voice, _ reader: ClipReader, _ evaluator: Evaluator, _ plan: SoundPlan, _ pool: SourcePool) {
        voice = v
        self.reader = reader
        self.evaluator = evaluator
        isLevel = !v.clip.prop("volume").isAnimated && !v.clip.prop("pan").isAnimated
        last = v.last
        var tail = 0.0, memory = 0.0
        for e in v.clip.effects {
            guard let def = EffectRegistry.shared[e.type], let unit = SoundUnits.make(e.type) else { continue }
            let atEnd = evaluator.values(e, def, clip: v.clip, at: v.clip.duration)
            stations.append(Station(unit: unit, effect: e, def: def, fixed: e.params.values.contains { $0.isAnimated } ? nil : atEnd, before: delay))
            unit.meet(v, in: plan, pool)
            delay += unit.delay
            memory += unit.memory(atEnd)
            tail += unit.tail(atEnd)
        }
        warmth = Int(memory * Mixer.rate)
        if v.rings { last += min(VoicePlayer.longestTail, Int(tail * Mixer.rate)) }
    }

    /// Runs the effects through what came just before a block, so that they are in the state they would be in had it played all along.
    func warmUp(to block: Int, wait: Bool) {
        // Asks for the start of its file early, so that it is there in time.
        _ = reader.read(max(voice.first, block), 1, buffer.l, buffer.r, wait: false)
        guard !stations.isEmpty else { return }
        let size = VoicePlayer.size
        var n = max((voice.first - delay).floored(by: size), (block - warmth - delay).floored(by: size)) * size
        while n < block { _ = render(n, wait); n += size }
    }

    /// Adds a block of the composition.
    func add(_ n: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        let size = VoicePlayer.size
        guard n + delay + size > voice.first else { return true }
        let whole = render(n, wait), rings = voice.rings && !stations.isEmpty
        guard n + size > voice.first else { return whole }
        Fader.apply(voice.opening, n, size, buffer.l, buffer.r)
        if !rings { Fader.apply(voice.closing, n, size, buffer.l, buffer.r) }
        for f in voice.more { Fader.apply(f, n, size, buffer.l, buffer.r) }
        level(n, l, r)
        return whole
    }

    /// Its sound for a block, before fades and volume.
    private func render(_ n: Int, _ wait: Bool) -> Bool {
        let size = VoicePlayer.size, step = VoicePlayer.step, l = buffer.l, r = buffer.r
        let at = n + delay, a = min(max(voice.first - at, 0), size), b = max(a, min(voice.last - at, size))
        (l).clear(a); (r).clear(a)
        (l + b).clear(size - b); (r + b).clear(size - b)
        let whole = b == a || reader.read(at + a, b - a, l + a, r + a, wait: wait)
        // Sound that arrives late comes in softly.
        if whole && hadHole { Fader.apply(Fade(from: at, to: at + size, rises: true), at, size, l, r) }
        hadHole = !whole
        guard !stations.isEmpty else { return whole }
        // What effects repeat must not begin or end with a click.
        let edge = SoundPlan.edge
        Fader.apply(Fade(from: voice.first, to: voice.first + min(edge, voice.opening.to - voice.first), rises: true), at, size, l, r)
        Fader.apply(Fade(from: voice.last - min(edge, voice.last - voice.closing.from), to: voice.last, rises: false), at, size, l, r)
        let c = voice.clip, offset = Int((c.sourceIn / c.speed * Mixer.rate).rounded()) - voice.start
        for s in stations {
            var i = at - s.before, k = 0
            var old = s.fixed ?? evaluator.values(s.effect, s.def, clip: c, at: Double(i - voice.start) / Mixer.rate)
            while k < size {
                let new = s.fixed ?? evaluator.values(s.effect, s.def, clip: c, at: Double(i + step - voice.start) / Mixer.rate)
                s.unit.run(l + k, r + k, SoundUnit.Moment(from: old, to: new, isFixed: s.fixed != nil, time: i, clock: i + offset))
                old = new
                i += step
                k += step
            }
        }
        return whole
    }

    /// Adds the block at the clip's volume and place.
    private func level(_ n: Int, _ l: Samples, _ r: Samples) {
        let step = VoicePlayer.step, count = vDSP_Length(step), x = buffer.l, y = buffer.r
        func gains(_ i: Int) -> [Float] {
            let t = Double(i - voice.start) / Mixer.rate
            let v = evaluator.value(voice.clip, "volume", at: t).number / 100, p = evaluator.value(voice.clip, "pan", at: t).number / 100
            return VoicePlayer.gains(pan: p).map { Float($0 * v) }
        }
        var a = gains(n)
        if isLevel {
            let size = VoicePlayer.size
            if a[0] != 0 { l.add(x, size, gain: a[0]) }
            if a[1] != 0 { l.add(y, size, gain: a[1]) }
            if a[2] != 0 { r.add(x, size, gain: a[2]) }
            if a[3] != 0 { r.add(y, size, gain: a[3]) }
            return
        }
        for k in stride(from: 0, to: VoicePlayer.size, by: step) {
            let b = gains(n + k + step)
            for (i, from, to) in [(0, x, l), (1, y, l), (2, x, r), (3, y, r)] where a[i] != 0 || b[i] != 0 {
                var g = a[i], d = (b[i] - a[i]) / Float(step)
                vDSP_vrampmuladd(from + k, 1, &g, &d, to + k, 1, count)
            }
            a = b
        }
    }

    /// How much of left and right goes to the left side, then to the right side, for a place from -1 (left) to 1.
    /// In the middle nothing changes. A sound that is the same on both sides stays equally loud wherever it goes.
    static func gains(pan: Double) -> [Double] {
        let p = min(1, max(-1, pan)), root = 2.0.squareRoot(), angle = (1 - abs(p)) * .pi / 4
        let far = root * sin(angle), over = (1 - far) / root, near = root * cos(angle) - over
        return p <= 0 ? [near, over, 0, far] : [far, 0, over, near]
    }
}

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

/// The finished sound of a composition from some moment on.
final class MasterSession {
    let plan: SoundPlan
    private let mix: MixSession
    private let limiter = Limiter()
    private var now = Stereo(MixSession.size), next = Stereo(MixSession.size)
    private var nowIsWhole = true, nextIsWhole = true
    /// The sample that comes out next, and what of the block in hand is still to come.
    private(set) var position: Int
    private var used = MixSession.size
    /// The loudest sample on each side before the limiter, since it was last asked for.
    private var peaks: (Float, Float) = (0, 0)

    init(_ plan: SoundPlan, at sample: Int, _ pool: SourcePool, waits: Bool) {
        self.plan = plan
        position = sample
        let size = MixSession.size, warm = (Int(Limiter.memory * Mixer.rate) / size + 1) * size
        mix = MixSession(plan, at: sample - warm, pool, waits: waits)
        nextIsWhole = mix.next(next.l, next.r)
        while mix.position - size <= sample { step() }
        used = sample - (mix.position - 2 * size)
        peaks = (now.l.peak(size), now.r.peak(size))
    }

    private func step() {
        swap(&now, &next)
        nowIsWhole = nextIsWhole
        next.clear()
        nextIsWhole = mix.next(next.l, next.r)
        peaks = (max(peaks.0, now.l.peak(MixSession.size)), max(peaks.1, now.r.peak(MixSession.size)))
        limiter.run(now, next, MixSession.size)
        used = 0
    }

    /// False when something isn't decoded yet and was left silent.
    func read(_ count: Int, _ l: Samples, _ r: Samples) -> Bool {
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
