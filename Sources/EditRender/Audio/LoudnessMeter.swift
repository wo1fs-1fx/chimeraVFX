import Accelerate
import EditCore
import Foundation

/// How loud something is, in LUFS: the way video sites and broadcasters measure it, which goes by the ear (ITU-R BS.1770).
public struct Loudness: Sendable, Hashable {
    /// Of all that is heard. Pauses and what is much softer than the rest don't count. nil when it is silent.
    public var overall: Double?
    /// The same before the limiter turned down what was too much together.
    public var raw: Double?
    /// The loudest three seconds.
    public var loudest: Double?
    /// The highest sample before the limiter, in decibels: above 0 it would have clipped.
    public var peak = -120.0

    /// What videos on the web are played at. Louder ones are turned down there, softer ones stay softer than all the others.
    public static let usual = -14.0
    /// How many decibels the limiter took away. More than two can be heard: everything is equally loud, and drums lose their punch.
    public var squashed: Double { max(0, (raw ?? 0) - (overall ?? 0)) }
}

/// Adds up how loud a sound is.
final class LoudnessMeter {
    /// Samples in a tenth of a second.
    private static let step = 4800
    /// What the head does to a sound, and how little of the bass the ear notices.
    static let ear = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585, 1, -2, 1, -1.99004745483398, 0.99007225036621]

    private var ears = (0..<2).compactMap { _ in vDSP.Biquad(coefficients: LoudnessMeter.ear, channelCount: 1, sectionCount: 2, ofType: Float.self) }
    private var sum = 0.0, filled = 0
    /// The power of each tenth of a second, both sides together.
    private(set) var tenths: [Double] = []

    func add(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        guard count > 0, ears.count == 2 else { return }
        let x = [l, r].enumerated().map { ears[$0].apply(input: UnsafeBufferPointer(start: $1, count: count)) }
        var i = 0
        while i < count {
            let n = min(count - i, LoudnessMeter.step - filled)
            for s in x { s.withUnsafeBufferPointer { sum += Double(vDSP.sumOfSquares($0[i..<(i + n)])) } }
            i += n; filled += n
            if filled == LoudnessMeter.step { tenths.append(sum / Double(filled)); sum = 0; filled = 0 }
        }
    }

    static func level(_ power: Double) -> Double { 10 * log10(power + 1e-20) - 0.691 }

    /// The mean of 0.4 seconds at a time, without what is silent or ten decibels below the others.
    var overall: Double? {
        let blocks = runs(4).filter { LoudnessMeter.level($0) > -70 }
        guard !blocks.isEmpty else { return nil }
        let line = LoudnessMeter.level(vDSP.mean(blocks)) - 10
        return LoudnessMeter.level(vDSP.mean(blocks.filter { LoudnessMeter.level($0) > line }))
    }
    var loudest: Double? { runs(30).max().map(LoudnessMeter.level).flatMap { $0 > -70 ? $0 : nil } }

    /// The means over so many tenths, or over all there are.
    private func runs(_ n: Int) -> [Double] {
        let all = tenths.isEmpty && filled > 0 ? [sum / Double(filled)] : tenths, n = min(n, all.count)
        return n == 0 ? [] : (0...(all.count - n)).map { vDSP.mean(all[$0..<($0 + n)]) }
    }
}

extension Mixer {
    /// How loud a composition is, or one of its clips alone, or a part of either. Of more than five minutes it hears pieces from all over.
    public func measure(_ project: Project, comp id: ID, clip: ID? = nil, _ range: ClosedRange<Double>? = nil) -> Loudness {
        var plan = pool.plan(project, id), range = range
        if let clip, var c = project.comp(id), var k = c.clip(clip) {
            k.muted = false; k.solo = false; k.enabled = true
            k.transitionIn = nil; k.transitionOut = nil
            k.effects.removeAll { $0.type == "ducking" }
            c.clips = [k]; c.lanes = [:]
            plan = SoundPlan(project, c)
            range = range ?? k.start...k.end
        }
        guard let plan, !plan.voices.isEmpty else { return Loudness() }
        let size = MixSession.size, from = max(0, range?.lowerBound ?? 0), to = min(range?.upperBound ?? .infinity, Double(plan.voices.map(\.last).max() ?? 0) / Mixer.rate)
        guard to > from else { return Loudness() }
        let before = LoudnessMeter(), after = LoudnessMeter(), s = Stereo(size), long = to - from > 300, pieces = long ? 30 : 1
        var peak: Float = 0
        for i in 0..<pieces {
            let a = long ? from + (to - from - 10) * Double(i) / Double(pieces - 1) : from, b = long ? a + 10 : to
            var mix: MixSession?
            let session = MasterSession(at: Int(a * Mixer.rate), plan: plan) { [pool] first, l, r in
                let m = mix ?? MixSession(plan, at: first, pool, waits: true)
                mix = m
                // (The limiter also hears a little of what is before and after.)
                defer { if first + size > Int(a * Mixer.rate), first < Int(b * Mixer.rate) { before.add(l, r, size) } }
                return m.next(l, r)
            }
            for _ in 0..<max(1, Int((b - a) * Mixer.rate) / size) {
                session.read(size, s.l, s.r)
                after.add(s.l, s.r, size)
            }
            let p = session.takePeaks()
            peak = max(peak, p.0, p.1)
        }
        return Loudness(overall: after.overall, raw: before.overall, loudest: after.loudest, peak: 20 * log10(Double(peak) + 1e-6))
    }
}

extension SourcePool {
    /// A number that is worked out once.
    private final class Found { let lock = NSLock(); var level: Double? }

    /// How loud somebody speaks in what a clip plays, in LUFS. It is one number for the whole file, so that all parts of it sound alike however
    /// it was cut. nil when it is silent, and while playing also when not all of it is decoded yet.
    func speech(_ v: Voice, in plan: SoundPlan, waits: Bool) -> Double? {
        let source: SampleSource, key: String, length: Int, most: Int
        if v.clip.kind == .comp {
            guard let inner = v.clip.comp.flatMap({ plan.inner[$0] }) else { return nil }
            source = CompSound(inner, self, waits: waits); key = inner.key; length = inner.voices.map(\.last).max() ?? 0; most = 20
        } else {
            guard let item = plan.project.item(v.clip.media), let s = try? store.sound(item, project: plan.project.id) else { return nil }
            if !waits { s.goOn() }
            guard waits || s.isComplete, let n = try? s.length() else { return nil }
            source = s; key = s.key; length = n; most = 60
        }
        let found = shared("\(key)|speech") { Found() }
        found.lock.lock(); defer { found.lock.unlock() }
        if let l = found.level { return l }
        // Pieces of 0.4 seconds from all over it.
        let size = 19_200, count = min(most, max(1, length / size)), meter = LoudnessMeter(), s = Stereo(size)
        for i in 0..<count {
            guard source.read(count == 1 ? 0 : (length - size) / (count - 1) * i, size, s.l, s.r, wait: waits) else { return nil }
            meter.add(s.l, s.r, size)
        }
        found.level = meter.overall
        return found.level
    }
}
