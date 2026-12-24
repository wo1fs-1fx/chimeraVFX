import Accelerate
import EditCore
import Foundation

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

/// A clip's sound on its way through its effects, block by block. Effects may come late; the first ones get their input so much earlier
/// that what comes out at the end is in time.
final class Rack {
    /// An effect at work.
    private struct Station {
        let unit: SoundUnit
        let effect: Effect, def: EffectDef
        /// Its settings when nothing moves them.
        let fixed: ParamValues?
        /// Samples the effects before it are late.
        let before: Int
        /// How far settings have turned, by a sample: they are added up from the start of the clip, so that it doesn't matter where playing begins.
        var turned: [String: (at: Int, turns: Double)] = [:]
    }
    private static let size = MixSession.size, step = MixSession.step

    private let voice: Voice, input: SampleReader, evaluator: Evaluator
    /// The input is heard from `first` to `last` and gets soft edges when `isCut`.
    private let first: Int, last: Int, isCut: Bool
    private var stations: [Station] = []
    /// Samples the effects are late together, and samples they need to settle.
    private(set) var delay = 0, memory = 0
    /// Samples they go on after the input has ended.
    private(set) var tail = 0
    /// The block that comes next, when it runs.
    private var next = Int.min
    private var hadHole = false

    typealias SampleReader = (_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, _ wait: Bool) -> Bool

    init(_ voice: Voice, _ evaluator: Evaluator, first: Int, last: Int, isCut: Bool, _ input: @escaping SampleReader) {
        self.voice = voice; self.evaluator = evaluator; self.input = input
        self.first = first; self.last = last; self.isCut = isCut
    }

    var isEmpty: Bool { stations.isEmpty }
    /// Where the last effect falls silent.
    var end: Int { last + tail }

    func add(_ unit: SoundUnit, _ e: Effect, _ def: EffectDef, _ plan: SoundPlan, _ pool: SourcePool, waits: Bool) {
        let end = voice.clip.duration, p = evaluator.values(e, def, clip: voice.clip, at: end), isFixed = !e.params.values.contains { $0.isAnimated }
        unit.meet(voice, p, in: plan, pool, waits: waits)
        stations.append(Station(unit: unit, effect: e, def: def, fixed: isFixed ? p : nil, before: delay))
        delay += unit.delay
        // Settings that move: as long as it takes with any of them.
        let times = isFixed ? [] : e.params.values.flatMap { $0.keys.map(\.t) } + stride(from: 0, to: end, by: max(0.1, end / 16))
        let longest = times.map { unit.memory(evaluator.values(e, def, clip: voice.clip, at: $0)) }.reduce(unit.memory(p), max)
        memory += Int(longest * Mixer.rate)
        tail += Int(unit.tail(p) * Mixer.rate)
    }

    /// Makes the block that starts at sample `n`. Out of order, it first runs the effects through what came before, so that they
    /// are in the state they would be in had it played all along. False when something is missing for now.
    func render(_ n: Int, _ l: Samples, _ r: Samples, _ wait: Bool) -> Bool {
        let size = Rack.size
        if n != next, !stations.isEmpty {
            var i = max((first - delay).floored(by: size), (n - memory - delay).floored(by: size)) * size
            while i < n { _ = make(i, l, r, wait); i += size }
        }
        next = n + size
        return make(n, l, r, wait)
    }

    private func make(_ n: Int, _ l: Samples, _ r: Samples, _ wait: Bool) -> Bool {
        let size = Rack.size, step = Rack.step, at = n + delay
        let a = min(max(first - at, 0), size), b = max(a, min(last - at, size))
        l.clear(a); r.clear(a)
        (l + b).clear(size - b); (r + b).clear(size - b)
        var whole = b == a || input(at + a, b - a, l + a, r + a, wait)
        // Sound that arrives late comes in softly.
        if whole && hadHole { Fader.apply(Fade(from: at, to: at + size, rises: true), at, size, l, r) }
        hadHole = !whole
        guard !stations.isEmpty else { return whole }
        if isCut {
            // What effects repeat must not begin or end with a click.
            let open = min(SoundPlan.edge, voice.opening.to - first), close = min(SoundPlan.edge, last - voice.closing.from)
            Fader.apply(Fade(from: first, to: first + open, rises: true), at, size, l, r)
            Fader.apply(Fade(from: last - close, to: last, rises: false), at, size, l, r)
        }
        let c = voice.clip, offset = Int((c.sourceIn / c.speed * Mixer.rate).rounded()) - voice.start
        for k in stations.indices {
            let s = stations[k]
            var i = at - s.before
            func settings(_ i: Int) -> ParamValues { s.fixed ?? evaluator.values(s.effect, s.def, clip: c, at: Double(i - voice.start) / Mixer.rate) }
            func presence(_ i: Int) -> Double { i >= first && i < last ? 1 : 0 }
            var old = settings(i)
            for j in stride(from: 0, to: size, by: step) {
                let new = settings(i + step), at = i
                let moment = SoundUnit.Moment(from: old, to: new, isFixed: s.fixed != nil, time: i, clock: i + offset, presence: (presence(i), presence(i + step))) { [unowned self] id in
                    if s.fixed != nil { return (Double(at + offset) / Mixer.rate * old[id], Double(at + offset + step) / Mixer.rate * old[id]) }
                    return turns(k, id, at)
                }
                if !s.unit.run(l + j, r + j, moment) { whole = false }
                old = new
                i += step
            }
        }
        return whole
    }

    /// Turns of a moving setting at sample `i` and one step later.
    private func turns(_ k: Int, _ id: String, _ i: Int) -> (Double, Double) {
        let s = stations[k], step = Rack.step
        guard let spec = s.def.param(id) else { return (0, 0) }
        func value(_ i: Int) -> Double {
            evaluator.value(s.effect.params[id], spec, clip: voice.clip, at: Double(i - voice.start) / Mixer.rate, key: "\(voice.clip.id).\(s.effect.id).\(id)").number
        }
        var (at, sum) = s.turned[id] ?? (Int.max, 0)
        // From the first step of the clip on, which lies on the same grid as all others.
        if at > i { at = i - max(0, (i - first).floored(by: step)) * step; sum = 0 }
        var v = value(at)
        while at < i {
            let next = value(at + step)
            sum += (v + next) / 2 * Double(step) / Mixer.rate
            v = next
            at += step
        }
        stations[k].turned[id] = (at, sum)
        return (sum, sum + (v + value(i + step)) / 2 * Double(step) / Mixer.rate)
    }
}

/// A rack as a source that can be read anywhere, for changes of pitch in the middle of the effects.
final class RackSound: SampleSource {
    private let rack: Rack, pages = PageCache(keep: 8)
    init(_ rack: Rack) { self.rack = rack }

    func read(_ from: Int, _ count: Int, _ l: Samples, _ r: Samples, wait: Bool) -> Bool {
        pages.read(from, count, l, r, wait: wait) { first, out, wait in
            var whole = true
            for i in stride(from: 0, to: PageCache.size, by: MixSession.size) where !rack.render(first + i, out.l + i, out.r + i, wait) { whole = false }
            return whole
        }
    }
}

/// Plays one clip: its source through its effects, faded, at its volume and place.
final class VoicePlayer {
    /// The most that effects are late together, and the longest they ring on.
    static let lead = 1 << 16, longestTail = 12 * 48_000
    private static let size = MixSession.size, step = MixSession.step

    private let voice: Voice
    private let reader: ClipReader, rack: Rack, evaluator: Evaluator
    private let waits: Bool, rings: Bool
    /// Where it can no longer be heard, with what rings on.
    let last: Int
    /// The block that was worked out last, whether any of it can be heard, and whether nothing is missing in it.
    private let buffer = Stereo(MixSession.size)
    private var isHeard = false, isWhole = true
    /// How much of each side goes to each side, when that never changes.
    private let steady: [Float]?
    /// Whether expressions are at work while it is rendered: in its effects, or in its time.
    let hasExpressions: Bool

    /// nil when its file can't be read.
    init?(_ v: Voice, _ evaluator: Evaluator, _ plan: SoundPlan, _ pool: SourcePool, waits: Bool) {
        let effects = v.clip.effects.compactMap { e in EffectRegistry.shared[e.type].map { (effect: e, def: $0) } }
        // A steady change of pitch before anything else is best made together with the speed.
        var pitch = 1.0, done = 0
        for e in effects {
            guard let shift = PitchShift(e.effect, e.def), shift.isFixed else { break }
            pitch *= shift.ratio(v.clip, 0, evaluator)
            done += 1
            if SoundUnits.make(e.effect) != nil { break }
        }
        guard let reader = pool.reader(for: v, pitch: pitch, in: plan, evaluator, waits: waits) else { return nil }
        var rack = Rack(v, evaluator, first: v.first, last: v.last, isCut: true, reader.read)
        for (i, e) in effects.enumerated() {
            if i >= done, let shift = PitchShift(e.effect, e.def) {
                func ratio(_ sample: Int) -> Double { shift.ratio(v.clip, Double(sample - v.start) / Mixer.rate, evaluator) }
                let source = RackSound(rack), first = v.first.floored(by: MixSession.step) * MixSession.step
                let shifted = shift.isFixed ? PitchReader(source, ratio(v.start)) : PitchReader(source, PitchWarp(from: first, ratio))
                rack = Rack(v, evaluator, first: v.first, last: rack.end, isCut: false) { shifted.read($0, $1, $2, $3, wait: $4) }
            }
            if let unit = SoundUnits.make(e.effect) { rack.add(unit, e.effect, e.def, plan, pool, waits: waits) }
        }
        voice = v
        self.reader = reader; self.rack = rack; self.evaluator = evaluator; self.waits = waits
        let tail = min(VoicePlayer.longestTail, rack.end - v.last)
        rings = v.rings && tail > 0
        last = v.last + (rings ? tail : 0)
        let isLevel = !v.clip.prop("volume").isAnimated && !v.clip.prop("pan").isAnimated
        steady = isLevel ? VoicePlayer.gains(v, v.start, evaluator) : nil
        hasExpressions = v.clip.props["timeRemap"]?.expression != nil || v.clip.effects.contains { $0.params.values.contains { $0.expression?.isEmpty == false } }
    }

    /// Asks for the start of its file early, so that it is there in time.
    func start(at block: Int) {
        _ = reader.read(max(voice.first, block), 1, buffer.l, buffer.r, wait: false)
    }

    /// Works out a block of the composition.
    func render(_ n: Int, wait: Bool) {
        let size = VoicePlayer.size
        isHeard = false
        isWhole = true
        guard n + rack.delay + size > voice.first else { return }
        isWhole = rack.render(n, buffer.l, buffer.r, wait)
        guard n + size > voice.first else { return }
        isHeard = true
        Fader.apply(voice.opening, n, size, buffer.l, buffer.r)
        // What rings on ends by itself; the last bit is faded out so that the end is really silent.
        if rings { Fader.apply(Fade(from: last - (last - voice.last) / 4, to: last, rises: false), n, size, buffer.l, buffer.r) }
        else { Fader.apply(voice.closing, n, size, buffer.l, buffer.r) }
        for f in voice.more { Fader.apply(f, n, size, buffer.l, buffer.r) }
    }

    /// Adds the block that was worked out, at the clip's volume and place. False when something is missing in it for now.
    func add(_ n: Int, _ l: Samples, _ r: Samples) -> Bool {
        guard isHeard else { return isWhole }
        let size = VoicePlayer.size, step = VoicePlayer.step
        var a = steady ?? VoicePlayer.gains(voice, n, evaluator)
        for k in stride(from: 0, to: size, by: steady == nil ? step : size) {
            let b = steady ?? VoicePlayer.gains(voice, n + k + step, evaluator)
            for (i, from, to) in [(0, buffer.l, l), (1, buffer.r, l), (2, buffer.l, r), (3, buffer.r, r)] {
                SoundUnit.add(from + k, to: to + k, Double(a[i]), Double(b[i]), steady == nil ? step : size)
            }
            a = b
        }
        return isWhole
    }

    private static func gains(_ v: Voice, _ sample: Int, _ e: Evaluator) -> [Float] {
        let t = Double(sample - v.start) / Mixer.rate
        let volume = e.value(v.clip, "volume", at: t).number / 100, pan = e.value(v.clip, "pan", at: t).number / 100
        return gains(pan: pan).map { Float($0 * volume) }
    }

    /// How much of left and right goes to the left side, then to the right side, for a place from -1 (left) to 1.
    /// In the middle nothing changes. A sound that is the same on both sides stays equally loud wherever it goes.
    static func gains(pan: Double) -> [Double] {
        let p = min(1, max(-1, pan)), root = 2.0.squareRoot(), angle = (1 - abs(p)) * .pi / 4
        let far = root * sin(angle), over = (1 - far) / root, near = root * cos(angle) - over
        return p <= 0 ? [near, over, 0, far] : [far, 0, over, near]
    }
}
